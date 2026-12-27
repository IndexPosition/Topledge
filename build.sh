#!/bin/zsh
# Builds build/<name>.app. ./build.sh --install also puts it in /Applications (required by
# macOS 27) and opens it. --dist makes build/<name>.dmg for a GitHub release. The name comes from Resources/Info.plist.
set -e
cd "${0:a:h}"
[ -d /Applications/Xcode.app ] && export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
SDK=$(xcrun --sdk macosx --show-sdk-path); T=arm64-apple-macos26.0
NAME=$(plutil -extract CFBundleDisplayName raw Resources/Info.plist)
APP=build/$NAME.app; OBJ=build/obj
EXTRA=(); [ "$1" = --test ] && [ -f tests/Harness.swift ] && EXTRA=(-D STOW_TEST tests/Harness.swift)
mkdir -p $OBJ; rm -rf "$APP"; mkdir -p "$APP"/Contents/{MacOS,Resources,Frameworks}

[ -f tests/main.swift ] && { xcrun swiftc -sdk $SDK -target $T Sources/Model.swift tests/main.swift -o $OBJ/selfcheck; $OBJ/selfcheck; }

xcrun swiftc -swift-version 5 -O -wmo -parse-as-library -module-name Stow -sdk $SDK -target $T Sources/*.swift $EXTRA  \
  -o $APP/Contents/MacOS/Stow
cp Resources/Info.plist $APP/Contents/; cp Resources/Stow.sdef Resources/MACOS-UPDATE.md $APP/Contents/Resources/
# Loaded by /usr/bin/perl, not by Stow: see Resources/media.m
xcrun clang -fobjc-arc -fmodules -dynamiclib -arch arm64 -arch arm64e -mmacosx-version-min=26.0 Resources/media.m -o $APP/Contents/Frameworks/media.dylib
[ -f build/Stow.icns ] || { xcrun swift Resources/icon.swift build/Stow.iconset && iconutil -c icns build/Stow.iconset -o build/Stow.icns; }
cp build/Stow.icns $APP/Contents/Resources/

# A stable self-signed identity keeps the Accessibility grant across rebuilds; ad-hoc signatures lose it every time.
# Whoever can use this key can pass as Stow and use its permissions. So its password is random, lives in your login
# keychain (one entry per source folder), and macOS asks you before each build may read it: click Allow, not Always Allow.
KC=$PWD/.signing/stow.keychain-db
if [ -f $KC ]; then PW=$(security find-generic-password -a "$PWD" -s "Stow signing" -w 2>/dev/null || security find-generic-password -a stow -s "Stow signing" -w) || { echo "No access to the signing password"; exit 1; }
else PW=$(openssl rand -hex 24); fi
if [ ! -f $KC ]; then
  mkdir -p .signing; chmod 700 .signing
  openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -keyout .signing/k.pem -out .signing/c.pem -subj "/CN=Stow Local Signing" \
    -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey .signing/k.pem -in .signing/c.pem -out .signing/i.p12 -passout pass:stow
  security create-keychain -p $PW $KC; security set-keychain-settings $KC
  security import .signing/i.p12 -k $KC -P stow -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k $PW $KC >/dev/null
  security add-generic-password -U -a "$PWD" -s "Stow signing" -T "" -w $PW
  rm -f .signing/*.pem .signing/i.p12
fi
security unlock-keychain -p $PW $KC
HASH=$(security find-certificate -c "Stow Local Signing" -Z $KC | awk '/SHA-1/{print $3}')
# Hardened runtime: no injected libraries, which would inherit the Accessibility grant.
codesign --force --keychain $KC -s $HASH $APP/Contents/Frameworks/media.dylib || codesign --force -s - $APP/Contents/Frameworks/media.dylib
codesign --force --options runtime --entitlements Resources/Stow.entitlements --keychain $KC -s $HASH $APP || { echo "warning: ad-hoc signature, grants will not survive rebuilds"; codesign --force -s - $APP; }
security lock-keychain $KC

if [ "$1" = --install ] || [ "$1" = --test ]; then
  osascript -e 'if application id "app.stow.Stow" is running then tell application id "app.stow.Stow" to quit' 2>/dev/null || true
  sleep 1
  # an earlier copy under another name would be a second app with the same identity
  for old in /Applications/*.app; do [ "$(defaults read "$old/Contents/Info" CFBundleIdentifier 2>/dev/null)" = app.stow.Stow ] && rm -rf "$old"; done
  [ -e "/Applications/$NAME.app" ] && { echo "/Applications/$NAME.app is another app. Not touched."; exit 1; }
  ditto "$APP" "/Applications/$NAME.app"; open "/Applications/$NAME.app"
elif [ "$1" = --dist ]; then
  # DEVELOPER_ID="Developer ID Application: …" and NOTARY_PROFILE (xcrun notarytool store-credentials) make a DMG that opens without a warning
  if [ -n "$DEVELOPER_ID" ]; then
    codesign --force --timestamp -s "$DEVELOPER_ID" "$APP/Contents/Frameworks/media.dylib"
    codesign --force --timestamp --options runtime --entitlements Resources/Stow.entitlements -s "$DEVELOPER_ID" "$APP"
  fi
  D=$(mktemp -d); ditto "$APP" "$D/$NAME.app"; ln -s /Applications "$D/Applications"
  hdiutil create -quiet -ov -volname "$NAME" -srcfolder "$D" -format UDZO "build/$NAME.dmg"; rm -rf "$D"
  if [ -n "$NOTARY_PROFILE" ]; then xcrun notarytool submit "build/$NAME.dmg" --keychain-profile "$NOTARY_PROFILE" --wait; xcrun stapler staple "build/$NAME.dmg"; fi
  shasum -a 256 "build/$NAME.dmg"
fi
