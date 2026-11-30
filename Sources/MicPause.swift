import AppKit
import CoreAudio
import Foundation

struct PlayerInfo: Decodable {
    struct Track: Decodable { let videoId: String? }
    let isPlaying: Bool
    let isPaused: Bool
    let currentTrack: Track?
}

func microphoneActive() -> Bool? {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyProcessObjectList,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
    if size == 0 { return false }
    let stride = MemoryLayout<AudioObjectID>.stride
    guard Int(size) >= stride, Int(size) % stride == 0 else { return nil }
    var objects = [AudioObjectID](repeating: 0, count: Int(size) / stride)
    let result = objects.withUnsafeMutableBytes { bytes in
        AudioObjectGetPropertyData(system, &address, 0, nil, &size, bytes.baseAddress!)
    }
    guard result == noErr, Int(size) <= objects.count * stride, Int(size) % stride == 0 else { return nil }
    var unknown = false
    for object in objects.prefix(Int(size) / stride) {
        var input = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningInput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var running: UInt32 = 0
        var length = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(object, &input, 0, nil, &length, &running)
        if status == noErr {
            if running != 0 { return true }
        } else { unknown = true }
    }
    return unknown ? nil : false
}

final class MicPause: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let statusLine = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let toggle = NSMenuItem(title: "Enable MicPause", action: nil, keyEquivalent: "")
    private let detail = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private var timer: Timer?
    private var enabled = UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true
    private var inSession = false
    private var idleSince: TimeInterval?
    private var pausedPID: pid_t?
    private var pausedTrack: String?
    private var lastError: String?
    private var unknownCount = 0
    private var busy = false
    private let delay: TimeInterval = 1

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let title = NSMenuItem(title: "MicPause", action: nil, keyEquivalent: "")
        title.isEnabled = false
        statusLine.isEnabled = false
        detail.isEnabled = false
        menu.addItem(title)
        menu.addItem(statusLine)
        menu.addItem(detail)
        menu.addItem(.separator())
        toggle.target = self
        toggle.action = #selector(toggleEnabled)
        toggle.isEnabled = true
        menu.addItem(toggle)
        menu.addItem(.separator())
        let player = NSMenuItem(title: "Music player: Kaset", action: nil, keyEquivalent: "")
        player.isEnabled = false
        menu.addItem(player)
        let resume = NSMenuItem(title: "Resume delay: 1 second", action: nil, keyEquivalent: "")
        resume.isEnabled = false
        menu.addItem(resume)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit MicPause", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        quit.isEnabled = true
        menu.addItem(quit)
        statusItem.menu = menu
        updateUI()
        let t = Timer(timeInterval: 0.2, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    private func kasetPID() -> pid_t? {
        NSWorkspace.shared.runningApplications.first { $0.localizedName == "Kaset" }?.processIdentifier
    }

    private func script(_ command: String) -> String? {
        guard kasetPID() != nil else { return nil }
        let source = """
        if application "Kaset" is running then
            tell application "Kaset"
                with timeout of 5 seconds
                    \(command)
                end timeout
            end tell
        end if
        """
        var error: NSDictionary?
        let reply = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error = error {
            lastError = (error["NSAppleScriptErrorMessage"] as? String) ?? "Kaset automation failed"
            return nil
        }
        guard let value = reply?.stringValue else {
            lastError = "Kaset did not return a response"
            return nil
        }
        return value
    }

    private func playerInfo() -> PlayerInfo? {
        guard let json = script("get player info") else { return nil }
        do { return try JSONDecoder().decode(PlayerInfo.self, from: Data(json.utf8)) }
        catch { lastError = "Could not read Kaset playback state"; return nil }
    }

    private func pauseIfPlaying() {
        guard let pid = kasetPID(), let info = playerInfo(), info.isPlaying,
              let track = info.currentTrack?.videoId else { return }
        if script("pause\nreturn \"ok\"") == "ok" {
            pausedPID = pid
            pausedTrack = track
        }
    }

    private func resumeIfOwned() {
        defer { pausedPID = nil; pausedTrack = nil }
        guard let pid = pausedPID, let track = pausedTrack,
              kasetPID() == pid, let info = playerInfo(),
              info.isPaused, info.currentTrack?.videoId == track else { return }
        _ = script("play\nreturn \"ok\"")
    }

    @objc private func tick() {
        guard enabled, !busy else { return }
        busy = true
        defer { busy = false; updateUI() }
        guard let active = microphoneActive() else {
            idleSince = nil
            unknownCount += 1
            return
        }
        unknownCount = 0
        if active {
            idleSince = nil
            if !inSession {
                inSession = true
                lastError = nil
                pauseIfPlaying()
            }
        } else if inSession {
            let now = ProcessInfo.processInfo.systemUptime
            if idleSince == nil { idleSince = now }
            if now - (idleSince ?? now) >= delay {
                inSession = false
                idleSince = nil
                resumeIfOwned()
            }
        }
    }

    @objc private func toggleEnabled() {
        guard !busy else { return }
        enabled.toggle()
        UserDefaults.standard.set(enabled, forKey: "enabled")
        lastError = nil
        unknownCount = 0
        inSession = false
        idleSince = nil
        if !enabled { resumeIfOwned() } else { tick() }
        updateUI()
    }

    private func updateUI() {
        toggle.state = enabled ? .on : .off
        let symbol: String
        let message: String
        if !enabled {
            symbol = "mic.slash"; message = "Disabled"
        } else if lastError != nil || unknownCount >= 5 {
            symbol = "exclamationmark.circle"; message = "Needs attention"
        } else if pausedPID != nil {
            symbol = "pause.circle"; message = "Kaset paused for microphone"
        } else if inSession {
            symbol = "mic.fill"; message = "Microphone active"
        } else {
            symbol = "mic"; message = "Waiting for microphone"
        }
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: message)
            image?.isTemplate = true
            button.image = image
            button.toolTip = "MicPause: \(message)"
        }
        statusLine.title = message
        let explanation = lastError ?? (unknownCount >= 5 ? "Audio status unavailable" : "")
        detail.title = String(explanation.prefix(95))
        detail.isHidden = explanation.isEmpty
    }

    @objc private func quitApp() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        resumeIfOwned()
    }
}

let app = NSApplication.shared
let delegate = MicPause()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
