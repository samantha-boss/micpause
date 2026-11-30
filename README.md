# MicPause

A native macOS menu bar utility. When any app starts using a microphone (ChatGPT, Claude,
dictation, a call…), MicPause pauses **Kaset**; about one second after every microphone has
gone quiet it resumes — but only if MicPause was the one that paused it.

Native Swift, AppKit + SwiftUI, no third-party dependencies. Apple Silicon, macOS 14.2+.
Bundle identifier `local.micpause.menubar`.

## How it works

| Concern | Implementation |
| --- | --- |
| Microphone detection | Core Audio: `kAudioHardwarePropertyProcessObjectList` + `kAudioProcessPropertyIsRunningInput`, polled every 200 ms (unchanged from 1.0). Reads *metadata only*: which processes run input. No audio samples, no mic permission. |
| Session logic | `SessionTracker`: a session starts the moment any process runs input and ends after 1 s of continuous silence on **all** inputs. An unreadable status never counts as "released". |
| Pause ownership | `PauseOwnership` (process ID + track ID). Resume only if Kaset is the same process, still paused, on the same track. Music you paused yourself stays paused. |
| Kaset control | Native AppleScript (`get player info`, `pause`, `play`) on a background queue, so the UI never blocks. Kaset is never launched. |
| UI | `NSStatusItem` + `NSPopover` hosting SwiftUI. Menu bar icon is a monochrome SF Symbol: `mic`, `mic.fill`, `pause.circle`, `mic.slash`, `exclamationmark.circle`. |
| Launch at login | `SMAppService.mainApp` (no LaunchAgent). Status is read from the system before and after every change. |
| Settings | `UserDefaults` key `enabled` (same as 1.0). |

Privacy: entirely local. No network, analytics, telemetry, recordings, screen recording,
Accessibility, keyboard/mouse monitoring or entitlements. The only permission is Automation
(controlling Kaset), which macOS asks for.

## Layout

```
Sources/Core        pure logic: playback models, SessionTracker, AppStatus (unit-tested)
Sources/Detection   Core Audio microphone monitor
Sources/Playback    Kaset AppleScript controller
Sources/State       MicPauseModel (policy + app state)
Sources/Platform    LoginItemController (SMAppService)
Sources/UI          SwiftUI popover
Sources/App         main.swift, AppDelegate (status item, popover, quit)
Resources           Info.plist, AppIcon.icns
Tests               logic tests (Tests/main.swift) and popover renderer (Tests/Preview)
design              reference images (popover, app icon source)
scripts             build, install, rollback, test, preview, icon
```

## Build, install, update

Requires the Xcode Command Line Tools (`xcode-select --install`).

```sh
scripts/test.sh       # logic tests
scripts/build.sh      # build + validate into ./build/MicPause.app (nothing installed)
scripts/install.sh    # build, validate, back up, quit old, replace, launch, verify
```

`scripts/install.sh` is also the update procedure; run it again after any change. It:

1. builds and validates in a staging directory (Info.plist, icon, arm64, code signature,
   no entitlements). Nothing is touched if this fails;
2. backs up every existing MicPause.app to
   `~/Library/Application Support/MicPause/backups/<timestamp>/`;
3. quits the running app with SIGTERM, which the app handles by releasing a pause it owns
   (it never force-kills);
4. replaces `/Applications/MicPause.app` and removes a duplicate in `~/Applications`;
5. launches the app and reports: installed copies (expect 1), running processes (expect 1),
   and whether any legacy background service exists (expect no).

The app icon (`Resources/AppIcon.icns`) lives inside the bundle and is declared in
`Info.plist` (`CFBundleIconFile`), so it survives every rebuild. To regenerate it from
`design/app-icon.png` (transparent squircle, Apple icon grid): `scripts/make-icon.sh`.

**Signing and permissions.** The app is ad hoc signed with the stable identifier
`local.micpause.menubar`. An ad hoc signature changes with every build, so macOS may ask
again for Automation permission (MicPause → Kaset) after an update. Click **OK**.
Nothing else is reset.

## Rollback

```sh
scripts/rollback.sh                    # restore the most recent backup
scripts/rollback.sh "<backup-dir>"     # or a specific one
```

The backup `…/backups/20261130-123120` holds the original 1.0 exactly as it was installed
(both the `/Applications` and the former `~/Applications` copy). The original 1.0 source
is also in Git (tag `original-1.0`) if the backup is ever lost.

## Legacy command-line version

These must stay absent and nothing here recreates them: `~/.local/micpause`,
`~/Library/LaunchAgents/local.micpause.plist`, launchd service `local.micpause`.
`scripts/install.sh` reports if any of them reappear.

## Manual checks (need a real microphone or a macOS prompt)

See CHANGELOG.md for the 1.1 verification record and the checks still pending.
