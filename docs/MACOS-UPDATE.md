# Repairing Topledge after a macOS update

Paste this whole text into a coding assistant opened in the Topledge source folder. (Topledge › Settings › Updates › Copy Repair Prompt adds a report from the Mac at the end.)

---

macOS was updated. Check whether Topledge still works on it, repair what broke, and change nothing else.

1. Read `README.md` and the report at the end of this text. Every macOS interface that can break is listed in `Sources/Compat.swift`, with the file that uses it.
2. Run `sw_vers` and `./build.sh`. The logic checks in `tests/main.swift` must pass.
3. For each part marked BROKEN:
   - **Hiding menu bar items**: `MenuBarClientCore`, classes `MBAssessmentModeConfiguration` and `MBAssessmentModeAssertion`. List their methods on this Mac with `class_copyMethodList` and compare with `sym` at the top of `Sources/Engine.swift`. If the classes are gone, look for their successor in `MenuBarClient`, `MenuBarClientCore` and `SkyLight`.
   - **System items**: probe the codes 0 to 63 again, one at a time, and update `systemItems` in `Sources/Model.swift`.
   - **Menu bar process or real icons**: find which process and window layer draw the menu bar (`CGWindowListCopyWindowInfo`), then update `com.apple.MenuBarAgent` and layer 24 in `Sources/AX.swift` and `Sources/Engine.swift`. Expect one window per display *and* Space.
   - **Now playing**: run the helper by hand as `NowPlaying.start` in `Sources/Media.swift` does, and compare the names in `Resources/media.m` with the symbols in `MediaRemote`.
   - **Brightness**: the three functions of `DisplayServices` in `Sources/Media.swift`.
   - **Lock and Dark Mode switches**: `Switch.lockCall` and `Switch.darkCall` in `Sources/Media.swift`.
4. Keep every fallback: if an interface is missing, Topledge says so and the rest keeps working. Never crash on a missing class or symbol.
5. Test on the Mac, with and without an external display: hide, show, open a hidden item, plug a display in and out, music in the notch, a shelf.
6. Set `Compat.tested` to the new version, raise `CFBundleShortVersionString`, and run `./build.sh --install`.

