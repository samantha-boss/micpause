# Changelog

## 1.2 — More players

### Added
- Spotify and Apple Music alongside Kaset. Every running player that is playing is paused when
  a microphone session starts; each is resumed independently under the same ownership checks
  (same process, still paused, same track). Only running players are ever contacted, and none
  is ever launched.
- The popover shows the relevant player's name, state and track (the one MicPause paused,
  else one that is playing). Notices name the player involved.
- Tests for Spotify/Music reply parsing and for which player is shown.

### Changed
- `NSAppleEventsUsageDescription` now mentions all supported players (it named only Kaset).
- Internal: `KasetController` -> `PlayerController`; track identity is a generic `id`
  (Kaset videoId, Spotify track URI, Music persistent ID).

### Not included
- Browser players (YouTube, Spotify Web): controlling them needs per-browser JavaScript-from-
  Apple-Events and cannot verify what MicPause paused. System-wide media control would need a
  private API and cannot honour the "only resume what I paused" rule.

### Untested
- Spotify (not installed here) and live Music/Kaset pause and resume (needs a real mic). The
  Music script compiles (`osacompile`).

## 1.1 — Popover interface

### Changed
- Plain `NSMenu` replaced by an `NSPopover` with SwiftUI content following
  `design/popover-reference.png`: header with health dot, microphone → pause hero, Kaset
  player row (state, optional track and artist), Auto pause and Launch at login switches, Quit.
- Menu bar icon is a monochrome template SF Symbol per state; clicking toggles the popover.
- Source split into `Core`, `Detection`, `Playback`, `State`, `Platform`, `UI`, `App`.
- AppleScript now runs on a background queue; the UI and the 200 ms poll are never blocked.

### Added
- Launch at login through `SMAppService.mainApp` (handles "requires approval" and errors).
- Bundled `AppIcon.icns` (transparent squircle from `design/app-icon.png`).
- Discreet messages: Kaset not running, Automation permission denied (with a button to the
  right Settings pane), microphone status unavailable, Kaset commands failing.
- Graceful SIGTERM handling and a quit path that releases a pause MicPause owns.
- Scripts: build, install (backup + verify), rollback, test, preview, icon.
- Logic tests (session timing, multiple microphone users, unknown readings, pause ownership,
  status mapping).

### Preserved
Core Audio detection (verbatim), 200 ms poll, 1 s resume delay, pause ownership by process
ID and track ID, `enabled` default, bundle id, executable name, `LSUIElement`, minimum
macOS 14.2, Apple Events usage description.

### Fixed (during the upgrade)
- Duplicate installation: identical copies existed in `/Applications` and `~/Applications`.
  Both were backed up; only `/Applications/MicPause.app` remains.

- Quit hung when MicPause owned a pause (`terminateLater` never ran); now cancel, release, terminate.
- Review fixes: a transient Kaset failure no longer loses the resume (up to 3 bounded retries);
  a quick Auto pause off/on during an in-flight pause no longer leaves music paused; quitting
  during an in-flight pause waits for it.

### Known limitation
Logout/restart while MicPause owns a pause is cancelled once by the release step (unverified
how macOS treats this); the release takes at most a few seconds.

### Verification record (this machine, arm64, macOS 27.2)
Done: `scripts/test.sh` 50/50; build + validate; install; one copy, one process, no Dock
icon (`LSUIElement`), no network sockets, no entitlements, no legacy service; graceful quit
via SIGTERM in about 250 ms; rollback to the byte-identical 1.0 and re-install; popover
rendered in six states in light and dark (`scripts/preview.sh`).

Pending (need you): menu bar icon visible; popover opens and looks right in both
appearances; Automation prompt for Kaset; real pause/resume with a built-in mic, AirPods Max
and an external mic; two apps using the mic at once; music paused by hand stays paused;
Launch at login switch against Login Items; Auto pause persistence across relaunch;
Quit while music is paused by MicPause; Finder shows the icon.

## 1.0
Original single-file menu bar app (tag `original-1.0`).
