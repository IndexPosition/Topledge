# How Topledge is built

Plain Swift with AppKit and SwiftUI. No packages and no Xcode project: `build.sh` runs the compiler.

    ./build.sh              check the logic and build build/Topledge.app
    ./build.sh --install    the same, then put it in /Applications and open it
    ./build.sh --dist       also make build/Topledge.dmg
    ./build.sh --test       install a build with tests/Harness.swift

`--test` adds a harness that lets any program on the Mac make Topledge click and drag. Run `./build.sh --install` when you are done, and never leave a test build installed.

## Names

The app was called Stow before version 3.1. Its bundle id (`app.stow.Stow`), settings folder, log file, `stow://` links and source names stay, because macOS ties permissions and settings to them. `./tools/rename.sh NewName` changes the name people see.

## Signing

The first build creates a certificate in `.signing/`. Keep that folder and never share it: it is what lets the Accessibility permission survive a rebuild. Its password is in your login keychain, and macOS asks before each build may read it. Click Allow, not Always Allow, so other programs cannot sign as this app.

With a paid Apple account, set `DEVELOPER_ID` and `NOTARY_PROFILE` for `--dist` to make a DMG that opens without a warning.

## Files

| File | What is in it |
| --- | --- |
| `Sources/Model.swift` | Settings and all plain logic, checked by `tests/main.swift` on every build |
| `Sources/Engine.swift` | Finding, hiding and opening menu bar items |
| `Sources/AX.swift` | Accessibility helpers and icon pictures |
| `Sources/App.swift` | Start, menu, links, AppleScript, pointer |
| `Sources/Notch.swift`, `NotchWidgets.swift` | The notch panel and its widgets |
| `Sources/Shelf.swift`, `ShelfActions.swift` | Shelves, drag and drop, actions |
| `Sources/Panels.swift` | Second Bar, Command Bar, clipboard |
| `Sources/Media.swift`, `Resources/media.m` | Now playing, sound, brightness, timers, switches |
| `Sources/Live.swift` | Custom items, system load, triggers |
| `Sources/Settings.swift` | The settings window |
| `Sources/Compat.swift` | Self-test after macOS updates |

Settings, shelves and notes are in `~/Library/Application Support/Stow/`, the log is `~/Library/Logs/Stow.log`.

## How it works

**Hiding.** macOS 27 draws the whole menu bar as one window, so items can no longer be pushed off screen. Topledge gives `MenuBarAgent` an allow-list through the private framework `MenuBarClientCore` (`MBAssessmentModeAssertion`). macOS drops the list when Topledge quits, so every item comes back even after a crash. Notification Center does not open while a list is active, so Topledge lifts it for a moment when the clock is clicked.

**Icons.** Real icons are cut out of pictures of the bar. macOS keeps one bar per display and Space. Those out of sight lag behind and the one on an unused display is faded, so an icon is kept only if it fits its frame and looks the same twice in a row.

**Now playing.** macOS only answers Apple-signed programs, so `media.m` runs inside `/usr/bin/perl`.

**After a macOS update.** `Compat.swift` checks every private interface and says what broke. [MACOS-UPDATE.md](MACOS-UPDATE.md) is the repair guide.

## Keeping it fast

At 120 Hz a frame lasts 8 ms, so work on the main thread is easy to feel.

- Questions about running apps go to another process and take about 50 ms for all of them. Ask off the main thread.
- The notch is laid out once at its full size, and only the shape around it grows.
- A slider in Settings uses `SmoothSlider`, so its pane is not drawn again for every pixel.
- `configChanged` tells a part only about settings it uses.

The harness commands `sweep`, `work`, `stall` and `lag` in `tests/Harness.swift` measure this.

## Security

- The hardened runtime with library validation keeps other programs from loading code into the app and using its permissions.
- Any web page can open a `stow://` link. Links therefore only show, hide, search, open an empty shelf and switch profiles. Opening an item needs AppleScript.
- Importing settings lists every command and launcher entry in the file and asks before it keeps them.
- Scripts in custom items and triggers run as the user. Only add ones you trust.
- Shelf actions pass file paths as arguments, never as part of a command. Results are new files. Only Rename, Move To and Move to Trash touch the originals, and none of them overwrites a file.
- Shelves and notes are readable only by the user.

## Website

`site/` is one static page. It is served from the `gh-pages` branch:

    git subtree push --prefix site origin gh-pages
