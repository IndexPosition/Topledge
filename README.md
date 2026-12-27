<p align="center"><img src="https://indexposition.github.io/Topledge/img/icon.png" width="96" alt=""></p>
<h1 align="center">Topledge</h1>
<p align="center">Menu bar manager, notch panel and file shelf for the Mac, in one free app.</p>
<p align="center">
  <a href="https://github.com/IndexPosition/Topledge/releases/latest">Download</a> ·
  <a href="https://indexposition.github.io/Topledge/">Website</a> ·
  <a href="LICENSE">MIT license</a>
</p>

![The open notch with a song and the calendar](https://indexposition.github.io/Topledge/img/home.png)

Topledge hides menu bar items you do not need, fills the notch with things you use, and holds files while you drag. It works on every display, with or without a notch. Each part can be switched off.

**Needs macOS 27 on Apple silicon.**

## Install

1. Download **Topledge.dmg** from the [latest release](https://github.com/IndexPosition/Topledge/releases/latest).
2. Open it and drag Topledge into Applications. It has to run from there: macOS 27 hides menu bar apps that run from other folders.
3. Open Topledge. macOS blocks the first start, because the app is not signed with a paid Apple developer account. Click **Done**, not Move to Trash.
4. Open **System Settings › Privacy & Security**, scroll down to Security and click **Open Anyway**. You do this once.

If you would rather not trust a download, [build it yourself](#build-it-yourself). It takes one command.

Topledge asks for permissions only when a part needs them:

| Permission | What it is for |
| --- | --- |
| Accessibility | Finding and opening menu bar items |
| Screen Recording | Showing the real icons of hidden items. Optional |
| Calendar, Camera | The calendar and mirror widgets, if you use them |
| Location | Triggers that depend on the Wi-Fi network, if you use them |

## What it does

### Menu bar

Hide items and show them with a click, a scroll, a hotkey or by pointing at the bar. Keep different profiles for work, home or a certain display. Show an item only when it matters, such as the battery below 20%. Add your own items, and change the color and shape of the bar.

### Notch

Push the pointer against the top of the screen. You build the tabs yourself from 14 widgets: music, lyrics, calendar with join buttons, shelf, clipboard, hidden items, app launcher, switches, timer and focus rounds, system load, notes, to-dos, mirror and world clock.

![Editing a tab in place](https://indexposition.github.io/Topledge/img/edit.png)

### Shelf

<img src="https://indexposition.github.io/Topledge/img/list.png" width="330" align="right" alt="A shelf with six files">

Shake the pointer while you drag files, and a shelf opens next to it. Several files gather into one pile. Put them down, find the place they belong, and pick them up again. Move the shelf wherever you like. If you drop the files somewhere else, it goes away by itself.

Drop onto a tile to AirDrop, compress, convert or copy the path. The menu has more: share, copy or move to a folder, resize, remove a background, combine into a PDF, copy text from a picture, shrink a video, make a GIF, rename, and your own commands. Shelves can be named, colored, pinned, or docked to the screen edge.

<br clear="right">

### Command Bar

One search for menu bar items, shelf actions, notch tabs, tools and what you copied. Type `12` to start a 12-minute timer.

## Privacy

There is no account and no tracking. Topledge goes online for two things:

- a daily check of this repository for a new version, which you can turn off
- lyrics from [lrclib.net](https://lrclib.net), after you allow it: it sends the title, artist and length of the song

Clipboard history is off by default, stays in memory, and skips what password managers mark as secret.

## Good to know

These limits come from macOS 27:

- Whole apps are hidden, not single icons of one app. Battery, Clock, Sound, Wi-Fi and Control Center can be hidden one by one.
- Apps outside the Applications folder disappear while anything is hidden. The Menu Bar Items pane marks them.
- The Focus indicator and the camera and microphone indicators disappear while anything is hidden.
- Topledge has no actions in the Shortcuts app, because that needs a paid developer account. Use Open URLs with a `stow://` link, or Run AppleScript.

Topledge uses private parts of macOS, so an update can break something. It tests itself after each update, tells you what stopped working, and keeps the rest running.

## Build it yourself

    git clone https://github.com/IndexPosition/Topledge.git
    cd Topledge
    ./build.sh --install

This needs Xcode or its command line tools. There are no other dependencies.

The first build creates a signing certificate in `.signing/`. Keep that folder and never share it: it is what lets your permissions survive a rebuild. macOS asks before each build may read its password. Click Allow, not Always Allow.

Bug reports and ideas are welcome in [Issues](https://github.com/IndexPosition/Topledge/issues).

## Credits

The `MenuBarClientCore` call sequence and several macOS 27 findings come from Hidden Bar (MIT, Dwarves Foundation), SmartHiddenBar (MIT, Roy Padina) and Ellipsis (Apache 2.0, Ronny Haryanto).
