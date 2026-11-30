// Dependency-free test runner (XCTest is not available with the Command Line Tools).
// Compiled with Sources/Core/*.swift by scripts/test.sh.
import Foundation

var failures = 0
var checks = 0

func expect(_ condition: @autoclosure () -> Bool, _ name: String, line: Int = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("FAIL (line \(line)): \(name)")
    }
}

func info(playing: Bool = false, paused: Bool = false, id: String? = "abc",
          name: String? = "Song", artist: String? = "Band") -> PlayerInfo {
    PlayerInfo(isPlaying: playing, isPaused: paused,
               currentTrack: id.map { PlayerInfo.Track(videoId: $0, name: name, artist: artist) })
}

// MARK: SessionTracker

do {
    var t = SessionTracker(resumeDelay: 1)
    expect(t.update(.idle, now: 0) == nil, "idle outside a session does nothing")
    expect(t.update(.active, now: 1) == .began, "active starts a session")
    expect(t.update(.active, now: 1.2) == nil, "continued activity is not a new session")
    expect(t.update(.idle, now: 2) == nil, "idle starts the countdown, no resume yet")
    expect(t.update(.idle, now: 2.9) == nil, "still inside the 1 s delay")
    expect(t.update(.idle, now: 3.0) == .ended, "ends after 1 s of silence")
    expect(!t.inSession, "session closed")
}

do {
    var t = SessionTracker(resumeDelay: 1)
    _ = t.update(.active, now: 0)
    _ = t.update(.idle, now: 1)
    expect(t.update(.active, now: 1.5) == nil, "mic returns during the delay: same session")
    expect(t.update(.idle, now: 2) == nil, "countdown restarts from scratch")
    expect(t.update(.idle, now: 2.9) == nil, "0.9 s since the restart")
    expect(t.update(.idle, now: 3.0) == .ended, "ends 1 s after the restart")
}

do {
    var t = SessionTracker(resumeDelay: 1)
    _ = t.update(.active, now: 0)
    _ = t.update(.idle, now: 1)
    expect(t.update(.unavailable, now: 1.5) == nil, "unknown reading never ends a session")
    expect(t.update(.idle, now: 2.4) == nil, "unknown reset the countdown (0.9 s since)")
    expect(t.update(.unavailable, now: 5) == nil, "long outage keeps the session open")
    expect(t.inSession, "still in session while status is unknown")
    expect(t.update(.idle, now: 6) == nil, "countdown restarts after the outage")
    expect(t.update(.idle, now: 7) == .ended, "ends only after 1 s of confirmed silence")
}

do {
    // Several simultaneous microphone users: the reading stays active until all stop.
    var t = SessionTracker(resumeDelay: 1)
    expect(t.update(.active, now: 0) == .began, "first user")
    expect(t.update(.active, now: 0.2) == nil, "second user joins")
    expect(t.update(.active, now: 0.4) == nil, "first user leaves, second still active")
    expect(t.update(.idle, now: 0.6) == nil, "second user leaves")
    expect(t.update(.idle, now: 1.6) == .ended, "one resume after everyone stopped")
    expect(t.update(.idle, now: 3) == nil, "no second resume")
}

do {
    var t = SessionTracker(resumeDelay: 1)
    _ = t.update(.active, now: 0)
    t.reset()
    expect(!t.inSession, "reset clears the session")
    expect(t.update(.active, now: 1) == .began, "re-enabling while the mic is live starts a session")
}

// MARK: PauseOwnership

do {
    let owned = PauseOwnership(pid: 42, trackID: "abc")
    expect(owned.allowsResume(currentPID: 42, info: info(paused: true)), "same pid, paused, same track")
    expect(!owned.allowsResume(currentPID: 43, info: info(paused: true)), "Kaset restarted (new pid)")
    expect(!owned.allowsResume(currentPID: nil, info: info(paused: true)), "Kaset not running")
    expect(!owned.allowsResume(currentPID: 42, info: info(playing: true)), "user already resumed")
    expect(!owned.allowsResume(currentPID: 42, info: info(paused: true, id: "xyz")), "track changed")
    expect(!owned.allowsResume(currentPID: 42, info: info(paused: true, id: nil)), "no track")
}

// MARK: Decoding

do {
    let json = """
    {"isPlaying":true,"isPaused":false,"position":12.5,"duration":200,"volume":0.7,
     "currentTrack":{"videoId":"abc","name":"Song","artist":"Band","extra":1}}
    """
    let decoded = try? JSONDecoder().decode(PlayerInfo.self, from: Data(json.utf8))
    expect(decoded?.isPlaying == true, "decodes isPlaying")
    expect(decoded?.currentTrack?.videoId == "abc", "decodes videoId")
    expect(decoded?.currentTrack?.name == "Song" && decoded?.currentTrack?.artist == "Band", "decodes name/artist")
    let minimal = try? JSONDecoder().decode(
        PlayerInfo.self, from: Data(#"{"isPlaying":false,"isPaused":true,"currentTrack":{"videoId":"q"}}"#.utf8))
    expect(minimal?.currentTrack?.name == nil && minimal?.isPaused == true, "name/artist are optional (1.0 JSON)")
    expect((try? JSONDecoder().decode(PlayerInfo.self, from: Data("nope".utf8))) == nil, "garbage fails to decode")
}

// MARK: AppStatus

do {
    var s = AppStatus()
    expect(s.menuSymbol == "mic" && s.health == .healthy, "enabled and waiting")
    s.micActive = true
    expect(s.menuSymbol == "mic.fill", "microphone active")
    s.ownsPause = true
    expect(s.menuSymbol == "pause.circle", "paused by MicPause")
    s.issue = .commandFailed
    expect(s.menuSymbol == "exclamationmark.circle" && s.health == .attention, "error beats pause")
    s.issue = nil; s.micUnavailable = true
    expect(s.menuSymbol == "exclamationmark.circle", "mic status unavailable is an error")
    s.enabled = false
    expect(s.menuSymbol == "mic.slash" && s.health == .disabled, "disabled wins over everything")
    expect(s.notices.isEmpty, "no mic notice while disabled")
}

do {
    var s = AppStatus()
    s.player = PlayerStatus(state: .notRunning)
    expect(s.notices.map(\.text) == ["Start Kaset to use auto pause."], "Kaset not running")
    expect(s.health == .healthy, "Kaset closed is not an error")
    s.issue = .permissionDenied
    expect(s.notices.first?.action == .openAutomationSettings, "permission notice offers Settings")
    s.player = PlayerStatus(state: .paused, track: "Song", artist: "Band")
    s.ownsPause = true
    expect(s.playerStateText == "Paused by MicPause", "ownership shown")
    s.ownsPause = false
    expect(s.playerStateText == "Paused", "manual pause shown as plain Paused")
    expect(s.nowPlayingText == "Song — Band", "track line")
    s.player = PlayerStatus(state: .stopped, track: "Song", artist: "Band")
    expect(s.nowPlayingText == nil, "no track line when stopped")
}

print("\(checks - failures)/\(checks) checks passed")
exit(failures == 0 ? 0 : 1)
