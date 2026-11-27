# SpaceWall

[![Latest release](https://img.shields.io/github/v/release/ViThaDev/SpaceWall?label=release&color=3b82f6)](https://github.com/ViThaDev/SpaceWall/releases/latest) [![macOS](https://img.shields.io/badge/platform-macOS%2015%2B-1e293b)](https://github.com/ViThaDev/SpaceWall/releases/latest) [![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-ViThaDev-ffdd00?logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/ViThaDev)

A native macOS app for your own live video wallpapers. Built with SwiftUI,
AppKit and the official VideoLAN VLCKit framework. Requires macOS 15 or newer.

## Download & Installation

1. Download the latest `.dmg` installer **[here](https://github.com/ViThaDev/SpaceWall/releases/latest)**.
2. Open the downloaded `.dmg` and drag **SpaceWall.app** into **Applications**.
3. If macOS Gatekeeper warns on first launch (ad-hoc signed build), run once in Terminal:
   ```bash
   xattr -cr "/Applications/SpaceWall.app"
   ```

## Open the app

The built app is at **build/SpaceWall.app**. Double-click it, or run:

```sh
open build/SpaceWall.app
```

Use **+** to select videos, or drop files into the app. Imports are copied to a
local library and verified by decoding a video frame. Select a wallpaper on
Home, then click **Apply wallpaper**. Library provides preview, apply, and removal
actions through each card's menu or a right-click.

Wallpapers loop silently behind desktop icons on all connected displays. Closing
the window keeps playback running and hides its Dock icon; use the sparkle icon in the menu bar to reopen,
pause, stop, or quit. **Stop wallpaper** is also on Home, in the bottom bar,
and on the active Library card. Stop keeps the video in your library; Remove
deletes SpaceWall's local copy. Stop and Quit remove the desktop video windows.

Settings offers **Fill** (center crop) and **Fit** (full image with letterboxing).
**Menu bar appearance** defaults to **Matching tint**: a softly blurred strip
drawn from the active video's saved thumbnail with the selected Fill/Fit crop.
The tint stays steady while the video plays, including when the main window is
closed. It changes as soon as you click Apply, then rolls back if the new video
cannot play. SpaceWall does not take repeated playback snapshots or ask for Screen
Recording permission.
**Live video** removes the strip and exposes the existing full-display video;
neither mode starts another decoder. Menu controls remain native and clickable.

Turn off **Show menu bar background** in System Settings → Menu Bar to reveal
the appearance. Settings provides a shortcut and reports Reduce Transparency.
The menu-background preference is advisory only: an apparently compatible
setting does not prove that macOS is exposing the wallpaper. SpaceWall does
not change global system preferences or the selected Apple aerial.
Playback pauses for display sleep, computer sleep, and screen lock. Manual pause
is preserved when the display wakes. The selected wallpaper, active wallpaper,
placement, and pause setting are saved between launches. SpaceWall does not launch
automatically at login.

The Home preview stops decoding when the app loses focus, its window is covered,
minimized or closed, or the display sleeps/locks. The desktop keeps playing when
the window closes. Desktop playback uses separate windows above the existing
macOS wallpaper: SpaceWall does not disable Apple's underlying wallpaper service.
It remains necessary for the experimental lock screen. Its activity and total
battery impact still need a controlled measurement. No system appearance
preference is changed.

## Experimental live lock screen

Requires macOS 26 or later and a downloaded animated Apple wallpaper selected for
all displays and Spaces in System Settings → Wallpaper. Open SpaceWall Settings
and enable **Live lock screen — Experimental**. It starts off. Apply a compatible
MP4/MOV desktop video to prepare the same video for the lock screen. Desktop VLC
playback works independently; other formats keep working on the desktop and show
a separate lock-screen compatibility message.

Selecting another video changes the Home preview; click **Apply wallpaper** to
put it on the desktop. The desktop changes even while a lock-screen video is
preparing. SpaceWall cancels the older preparation and prepares the latest
selection. **Stop wallpaper** cancels preparation before restoring the previous
Apple aerial.

SpaceWall prepares a silent HEVC Main 10 MOV with temporal sample groups, repeating
short clips to at least five minutes. Compatible MP4/MOV sources are re-encoded
because passthrough files can lack the temporal data macOS uses during unlock.
The first preparation of a 4K clip can take several minutes; Settings shows its
progress. Validated preparations are cached, so later applications reuse them.
If hardware encoding is unavailable, desktop
playback continues and the previous lock-screen video stays in place. macOS controls playback
and framing; the Pause control pauses only the desktop.

This uses an unsupported, reversible downloaded-aerial replacement technique,
inspired by [the reference implementation](https://github.com/vlzuiev/animated/blob/master/Sources/LockScreenInstaller.swift).
The [temporal encoder research](https://github.com/AlexisBCD/macos-custom-video-wallpaper-fix)
guided the compatibility change for repeated lock/unlock cycles.
SpaceWall resolves the selected aerial from the current wallpaper configuration,
backs up its exact existing bytes, and atomically replaces that file. It never
chooses an arbitrary download. The installation journal and checksums allow
recovery after interruption. The backup survives SpaceWall video changes.

**Stop, disabling the toggle, Restore previous, and Quit restore the backed-up
video.** Quit stays open with an error if restoration fails. If macOS or another
app changes the installed file, SpaceWall preserves that change and the recovery
backup instead of overwriting it. Settings can open the recovery folder.

Only the current user's wallpaper renderer is refreshed, after installation,
restoration, and unlock. Refresh is deferred while locked. No privileged cache,
credentials, or login security setting is modified. macOS updates can change this
integration, so the feature remains experimental. A successful preparation status
does not prove animation on the actual lock screen; check real lock/unlock cycles.

The library lives at `~/Library/Application Support/SpaceWall/`. Your original
videos are never moved, edited, or deleted. No account, uploads, or online catalog
are involved. App operation does not require VLC to be installed separately.

## Build from source

Requires Xcode 16 or newer with its command-line tools selected. From this folder:

```sh
scripts/build.sh
open build/SpaceWall.app
```

The bootstrap downloads **VLCKit 3.7.3**, checks a pinned SHA-256 digest, and embeds
the universal macOS framework. The app executable is built for the current Mac's
architecture. The download is approximately 84 MiB and is cached locally. All
other app functionality uses Apple system frameworks.

`scripts/build.sh debug` produces a debug app. The project can also be opened in
Xcode using `Package.swift` after running `scripts/bootstrap-vlc.sh`. Use the build
script to produce a complete standalone app bundle, including VLC and the app icon.
The app is ad-hoc signed for local use. Public distribution and Apple notarization
are outside this first build.

## Validation

```sh
scripts/test.sh
scripts/smoke-test.sh
scripts/lock-screen-smoke-test.sh
```

Unit tests cover storage, metadata recovery, original preservation, invalid file
references, and pause policy. The smoke test creates synthetic video fixtures,
opens an isolated test library, and exercises the running app, including all five
container formats, desktop application, looping, pause/resume, failure handling,
window closing, and deletion. It temporarily displays test wallpapers and restores
the underlying desktop on completion. VLC in `/Applications` is needed only to
generate the additional test containers. Run the smoke test before the final
release build because it produces a debug app bundle.

The lock-screen smoke test uses a fake macOS wallpaper directory inside an
isolated library. It exercises preparation, checksum conflicts, cancellation,
backup preservation and asynchronous Quit restoration without touching actual
system wallpaper files. Actual lock/unlock checks must be performed separately;
the user unlocks their own Mac.

Results and UI captures are written under `build/fixtures/`. No test content is
preloaded into the normal personal library. Real hardware sleep/wake, physical
display hot-plug, and multi-display arrangements also deserve manual testing on
the target setup. Container support depends on its codecs; encrypted/DRM media
is not supported.

## Architecture

- `LibraryRepository`: atomic JSON metadata and copied media/thumbnail storage.
- `MediaInspector` and `VideoSession`: VLC decoding, thumbnails and silent playback.
- `DesktopWallpaperService`: non-interactive desktop windows, display changes and
  system suspension.
- `AppModel`: import/apply transactions, selection and saved settings.
- `LockScreenVideoPreparer` / `TemporalVideoEncoder`: validated silent temporal
  HEVC preparation and cache reuse.
- `MenuBarAppearanceService`: thumbnail tint and click-through menu-bar treatment.
- `LockScreenInstallationStore`: selected asset discovery, journaled replacement,
  backups, checksum verification and restoration.
- `LockScreenRendererRefresher` / `LockScreenService`: per-user refresh, deferred
  unlock handling and cancellation-aware coordination.
- SwiftUI screens plus an AppKit app delegate for the main window and menu bar.

Windows, editing, scheduling and playlists are deferred.
Third-party licensing and corresponding source links are in
`Resources/ThirdPartyNotices.md` and `Resources/VLCKit-COPYING.txt`.

The playback wrapper disables VLCKit's default pause-at-end behavior. Its player
subclass also overrides the pinned 3.x framework's internal `delaySleep` hook so
background wallpaper playback does not continuously reset the Mac's idle timer.
Recheck that hook when upgrading VLCKit.
