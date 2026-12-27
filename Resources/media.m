// Now-playing reader. Since macOS 15.4 only Apple-signed programs may ask MediaRemote what is playing, so Stow runs this
// library inside /usr/bin/perl. Writes one JSON line per change to stdout; reads commands ("0" play … or "seek 12.5") on stdin.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

static void (*getInfo)(dispatch_queue_t, void (^)(CFDictionaryRef));
static void (*getPlaying)(dispatch_queue_t, void (^)(Boolean));
static void (*getClient)(dispatch_queue_t, void (^)(id));
static void (*observe)(dispatch_queue_t);
static Boolean (*command)(int, CFDictionaryRef);
static void (*seek)(double);
static NSString *lastArt;
static NSData *lastLine;

static id value(NSDictionary *d, NSString *k) { return d[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:k]]; }

static void send(void) {
    dispatch_queue_t q = dispatch_get_main_queue();
    getInfo(q, ^(CFDictionaryRef raw) { NSDictionary *d = [(__bridge NSDictionary *)raw copy]; getPlaying(q, ^(Boolean playing) { getClient(q, ^(id client) {
        NSMutableDictionary *o = [@{@"playing": @(playing)} mutableCopy];
        for (NSString *k in @[@"Title", @"Artist", @"Album", @"Duration", @"ElapsedTime"]) { id v = value(d, k); if (v) o[k.lowercaseString] = v; }
        if ([value(d, @"Timestamp") isKindOfClass:NSDate.class]) o[@"at"] = @([value(d, @"Timestamp") timeIntervalSince1970]);
        SEL s = NSSelectorFromString(@"bundleIdentifier"), p = NSSelectorFromString(@"parentApplicationBundleIdentifier");
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        id app = [client respondsToSelector:p] ? [client performSelector:p] : nil;
        if (!app && [client respondsToSelector:s]) app = [client performSelector:s];
        if (app) o[@"app"] = app;
        NSData *art = value(d, @"ArtworkData");
        NSString *key = art ? [NSString stringWithFormat:@"%lu-%lu", (unsigned long)art.length, (unsigned long)art.hash] : @"";
        o[@"artID"] = key;
        if (art && ![key isEqual:lastArt]) o[@"art"] = [art base64EncodedStringWithOptions:0];
        lastArt = key;
        NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:o options:NSJSONWritingSortedKeys error:nil] mutableCopy];
        if ([line isEqual:lastLine]) return;
        lastLine = [line copy];
        [line appendBytes:"\n" length:1];
        fwrite(line.bytes, 1, line.length, stdout); fflush(stdout);
    }); }); });
}

__attribute__((visibility("default"))) void stow_media(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    getInfo = dlsym(h, "MRMediaRemoteGetNowPlayingInfo"); getPlaying = dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    getClient = dlsym(h, "MRMediaRemoteGetNowPlayingClient"); observe = dlsym(h, "MRMediaRemoteRegisterForNowPlayingNotifications");
    command = dlsym(h, "MRMediaRemoteSendCommand"); seek = dlsym(h, "MRMediaRemoteSetElapsedTime");
    if (!getInfo || !getPlaying || !getClient || !observe || !command) { fputs("{\"error\":\"MediaRemote changed\"}\n", stdout); exit(2); }
    observe(dispatch_get_main_queue());
    for (NSString *n in @[@"MediaRemoteNowPlayingInfoDidChange", @"MediaRemoteNowPlayingApplicationIsPlayingDidChange", @"MediaRemoteNowPlayingApplicationDidChange", @"PlaybackQueueContentItemArtworkChanged"])
        [NSNotificationCenter.defaultCenter addObserverForName:[NSString stringWithFormat:@"kMR%@Notification", n] object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *x) {
            send(); dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ send(); });   // artwork arrives a moment later
        }];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        char b[64];
        while (fgets(b, sizeof b, stdin)) {
            NSString *s = [@(b) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            dispatch_async(dispatch_get_main_queue(), ^{ if ([s hasPrefix:@"seek "]) { if (seek) seek([s substringFromIndex:5].doubleValue); } else command(s.intValue, NULL); });
        }
        exit(0);   // Stow is gone
    });
    send();
    CFRunLoopRun();
}
