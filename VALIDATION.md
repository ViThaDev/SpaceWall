# SpaceWall validation — 21 October 2026

Validated locally on Apple Silicon, macOS 27.0.1, using Xcode 27.1. The deployment
target is macOS 15; earlier supported macOS releases have not been exercised here.

## Automated results

- **27 unit tests passed:** file copies, original preservation, deletion, atomic
  metadata round trips, invalid/unsupported metadata, staging cleanup, and the
  interaction of manual pause with system suspension, and centered Fill/Fit
  geometry for landscape and portrait videos, old-library menu-bar defaults,
  saved menu-bar mode, immediate lock-screen switch persistence, and temporal
  sample-group scanning, and static menu-strip color and Fill/Fit geometry.
- Lock-screen unit cases cover exact selected-asset discovery, missing/ambiguous
  setup, stale defaults, backup preservation, failed replacements, interrupted
  installation/update/restoration, external checksum conflicts, unsafe records,
  damaged backups, older library files, and renderer deferral while locked.
- **47 running-app checks passed:** import and actual desktop playback for MP4,
  MOV, MKV, AVI and WebM, plus a 3840 × 2160 HEVC MP4; thumbnails and metadata;
  repeated looping; pause/resume; simulated display sleep/wake; manual-pause
  preservation; unreadable/corrupt video failures; background playback after
  closing the main window; Dock icon removal and restoration; persisted menu-bar
  modes; thumbnail tint updating on wallpaper switch and remaining stable while
  video changes and pauses; tint cleanup;
  stop; deletion; and restoration after a new launch.
- The working wallpaper survived failed imports and failed application attempts.
- The generated source fixtures remained present after removal of app-owned copies.
- **26 lock-screen integration checks passed** in an isolated fake wallpaper
  directory: disabled-by-default behavior, H.264/HEVC and portrait preparation,
  silent temporal HEVC validation, cache reuse, unsupported WebM behavior,
  unchanged imported originals, preserved baseline backups, Stop/disable recovery,
  cancellation, desktop switching during preparation, latest-selection lock
  installation, prompt Stop during conversion, checksum conflicts blocking Quit,
  and AppDelegate restoration verified after process exit.
- A separate isolated full-length check produced a **300-second**, silent
  temporal HEVC MOV in 32 seconds on this Mac. The output passed decoding and
  sample-group validation; the imported source checksum stayed unchanged.

Results: `build/fixtures/smoke-results.json`,
`build/fixtures/relaunch-results.json`, `build/fixtures/lock-screen-results.json`,
`build/switch-cancel-tests.log`, `build/switch-cancel-desktop-smoke.log`,
`build/switch-cancel-lock-smoke.log`, and the isolated
`build/full-prep.*/full-preparation-result.json`.

## Interface review

Reviewed captures of empty Home, populated Home, Import, Library and a compact
Library window. Home adapts its preview height to preserve space for the thumbnail
strip. Library scrolls and adjusts its column count. The native file picker was
opened and cancelled without adding a library entry.
The standalone release app was also exercised through the native file picker:
the selected video appeared on Home and could be applied as desktop wallpaper.

Captures are in `build/fixtures/`. Their artwork is generated test video content;
the capture tests used an isolated library.

The 1.1 release was also exercised through native Home and Settings controls.
The experimental toggle started off; applying the 4K HEVC test video and enabling
it produced a prepared installation. The active Home Stop button removed the
desktop surfaces. Quit was exercised with Settings open.

The 1.3 Settings view exposes Matching tint and Live video. The running-app
checks verified both preferences, thumbnail-derived color, click-through tint
windows, and the accessory Dock state after closing. An earlier attempt to take
repeated VLC snapshots displayed the snapshot filename across the wallpaper and
crashed the app; that sampling path has been removed. The user chose a steady
thumbnail tint without Screen Recording permission. A full-system menu-bar
screenshot was unavailable to the screen-capture tool, so actual visual
blending under this Mac's menu icons still needs a user check. macOS's own
**Show menu bar background** setting is currently enabled and can cover either
appearance; SpaceWall leaves it unchanged.

In 1.3.1, selecting a different card only updates the preview; Apply switches
the desktop immediately even if the old lock-screen encoding is running.
The isolated lock-screen checks confirmed that the latest selection wins, and
that Stop cancels an active 4K preparation promptly. These new checks use
temporary wallpaper folders, not the real lock screen.

In 1.3.2, the thumbnail tint is set when Apply starts and restored if playback
fails. The tiny blurred strip uses a CPU renderer so a busy GPU does not leave
it blank. All 27 unit tests passed. The separate desktop smoke app could not
register with macOS during this run and produced a crash alert before executing
checks; the earlier 47 running-app checks apply to 1.3.1, not this timing change.

## Actual lock-screen check on this Mac

The earlier release app installed the generated **Solar Tide HEVC** video using an
isolated library and the real, currently selected aerial. Its asset identifier
matched the live configuration; the backup checksum exactly matched the checksum
recorded before the test. The user locked/unlocked their Mac and reported:
**“The blue video moves.”** No credentials were requested or collected.

Afterward, Home's **Stop wallpaper** restored the exact pre-test video and marked
the installation restored. Reapplying and using **Quit from Settings** also
restored that exact checksum before process exit. The test did not change the
normal personal library. Recovery evidence is in `build/visual-review/`.

A 1.2 test with the user's 4K MOV produced a validated 300-second silent
temporal HEVC video and installed it using the same exact aerial backup. The
user saw moving video on the first lock, but reported black on the third quick
lock. macOS logs showed the aerial extension receiving SIGTERM during unlock
and WallpaperAgent subsequently reporting broken XPC connections. The macOS 27
unlock refresh now restarts both processes together. The user then completed
five lock/unlock cycles and reported animation each time. The user also kept
the Mac locked for about 30 seconds and reported moving video afterward. The switch now persists
immediately, and Settings displays encoding progress instead of an indefinite
spinner. Reuse of the validated file after relaunch was verified. Closing the
main window afterward left the SpaceWall process running with the installed
lock-screen record intact.

## Remaining manual coverage

The automated tests post workspace sleep/wake notifications to verify application
behavior; they do not put the physical Mac to sleep or lock the user's session.
Real lock/unlock, hardware sleep/wake, switching Spaces, and physical multi-monitor
attachment/removal should be checked on the user's target setup. Desktop surface
creation was verified against the displays available during the test.

Experimental lock-screen preparation and file recovery are implemented. Automated
tests use temporary folders and do not establish actual lock-screen animation.
Normal lock-screen animation, real renderer refresh, Stop and Quit restoration
were checked as described above. The third quick relock was black before the
macOS 27 refresh adjustment; five repeats and a roughly 30-second lock
succeeded afterward. Physical sleep/wake and display hot-plug remain manual coverage.
The thumbnail-tint overlay and live-video preference passed automated window and
persistence checks. Full-system visual blending under this Mac's menu icons still
needs a direct user check after **Show menu bar background** is turned off in
System Settings. The user reported black during the abandoned repeated-sampling
version. The current static tint has not yet been visually confirmed by the user.
Battery impact of the underlying Apple wallpaper has not been measured; the app
does not suspend Apple's wallpaper renderer. A matching tint is provided by a
click-through SpaceWall window, not a native macOS wallpaper setting.
In one background steady-state process sample after preparation, SpaceWall used
12.4% CPU while WallpaperAgent and WallpaperAerialsExtension each read 0.0%.
This is a point-in-time activity sample, not a battery-life measurement.
No public signing/notarization or installation into Applications was performed.
