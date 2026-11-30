<p align="center">
  <img src="docs/icon.png" width="128" alt="MicPause app icon">
</p>

<h1 align="center">MicPause</h1>

**A quiet macOS menu bar utility that pauses your music (Kaset, Spotify or Apple Music) the moment any app starts using a microphone, and resumes it afterwards.**

<p align="center">
  <img src="docs/popover-light.png" width="260" alt="MicPause popover, light appearance">
  &nbsp;&nbsp;
  <img src="docs/popover-dark.png" width="260" alt="MicPause popover, dark appearance">
</p>

## Why

Dictation, ChatGPT voice, Claude voice and calls all open the microphone while music keeps
playing, so you pause by hand and forget to resume. MicPause does both. It works with AirPods
Max, the built-in microphone and external microphones.

## What it does

- Pauses **Kaset, Spotify and Apple Music** (whichever are playing) **as soon as macOS reports microphone activation**, not when you start speaking.
- Resumes about **one second after every microphone has gone quiet**.
- Resumes **only music MicPause paused**. Music you paused yourself stays paused.
- Before resuming, checks it is the same player process and the same track.
- Does nothing when you merely switch apps, and never launches a player.
- Keeps working while the popover is closed. Launch at login and Auto pause are two switches.
- Never assumes the microphone was released if macOS can't say.

## How it works

```
Any app opens a microphone
        ↓
Core Audio reports an input process (polled every 200 ms, metadata only)
        ↓
Kaset / Spotify / Music playing?  →  pause it, remember process ID + track ID
        ↓
All microphones silent for 1 second
        ↓
Same process, still paused, same track?  →  resume
```

| Concern | Implementation |
| --- | --- |
| Detection | `kAudioHardwarePropertyProcessObjectList` + `kAudioProcessPropertyIsRunningInput` |
| Player control | Each player's native AppleScript commands on a background queue |
| UI | `NSStatusItem` + `NSPopover` hosting SwiftUI; monochrome SF Symbol menu bar icon |
| Launch at login | `SMAppService.mainApp` (no LaunchAgent) |
| Settings | `UserDefaults` |

## Privacy

Entirely local: no network, analytics, telemetry or cloud. MicPause never records or reads
audio and needs no microphone, screen recording, Accessibility or input-monitoring permission,
and no entitlements. The one permission is **Automation** (controlling a player), which macOS
asks for once per player, the first time that player is running and MicPause talks to it.
Players you don't have running are never contacted.

## Requirements

- Apple Silicon Mac, macOS 14.2 or later
- At least one supported player: Kaset (YouTube Music player), Spotify, or Apple Music. MicPause drives their AppleScript support
- Xcode Command Line Tools to build (`xcode-select --install`)

## Build and install

```sh
git clone https://github.com/samantha-boss/micpause.git
cd micpause
scripts/test.sh       # logic tests
scripts/build.sh      # build and validate into ./build/MicPause.app
scripts/install.sh    # build, back up, replace /Applications/MicPause.app, launch, verify
```

`scripts/install.sh` is also the update procedure. It builds in a staging folder first,
backs up the installed app to `~/Library/Application Support/MicPause/backups/`, quits the
running app gracefully, replaces it, relaunches and reports the result.

**Permissions after an update.** The app is ad hoc signed, which changes with every build, so
macOS may ask again to let MicPause control each player. Click **OK**. If you declined, open
System Settings → Privacy & Security → Automation and switch MicPause on for that player.

## Rollback

```sh
scripts/rollback.sh                  # restore the most recent backup
scripts/rollback.sh "<backup-dir>"   # or a specific one
```

## Limitations

- Kaset, Spotify and Apple Music only. Browser players (YouTube, Spotify Web) and other apps are
  not supported: they have no reliable, ownership-safe way to be paused and resumed. Spotify
  support was written from its documented AppleScript interface and has not been tested on a
  machine with Spotify installed.
- If two players are playing, both are paused and each is resumed on its own; the popover shows one.
- Logging out or restarting while MicPause holds a pause is delayed by a few seconds while it
  releases the pause.
- Ad hoc signed and not notarized, so it is built locally rather than downloaded.
- Microphone detection needs macOS 14.2+ (process-level Core Audio properties).

## Project layout

```
Sources/Core        pure logic: playback models, SessionTracker, AppStatus (unit-tested)
Sources/Detection   Core Audio microphone monitor
Sources/Playback    AppleScript controller for Kaset, Spotify and Music
Sources/State       MicPauseModel (pause/resume policy and app state)
Sources/Platform    LoginItemController (SMAppService)
Sources/UI          SwiftUI popover
Sources/App         main.swift, AppDelegate (status item, popover, quit)
Resources           Info.plist, AppIcon.icns
Tests               logic tests and a popover renderer
design              reference images
scripts             build, install, rollback, test, preview, icon
```

See [CHANGELOG.md](CHANGELOG.md) for the history and the verification record.

## License

MIT. See [LICENSE](LICENSE).
