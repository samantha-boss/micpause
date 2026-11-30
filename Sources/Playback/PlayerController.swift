import AppKit
import Foundation

enum PlayerResult<Value> {
    case value(Value)
    case notRunning
    case failure(PlaybackIssue)
}

/// Talks to Kaset, Spotify and Music through their native AppleScript commands.
///
/// All AppleScript runs on one serial queue, so the main thread (UI and the 200 ms
/// microphone poll) is never blocked by a slow player, and NSAppleScript is never used from
/// two threads at once. A player is never launched: every script is guarded by
/// `<application> is running`, and only running players are ever contacted.
final class PlayerController: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.micpause.player", qos: .userInitiated)

    /// PID of the running player, if any. Call on the main thread.
    static func runningPID(_ player: PlayerID) -> pid_t? {
        switch player {
        case .kaset:
            return NSWorkspace.shared.runningApplications
                .first { $0.localizedName == "Kaset" }?.processIdentifier
        case .spotify:
            return NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client")
                .first?.processIdentifier
        case .music:
            return NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
                .first?.processIdentifier
        }
    }

    func info(_ player: PlayerID) async -> PlayerResult<PlayerInfo> {
        switch await run(Self.infoCommand(player), on: player) {
        case .value(let reply):
            if let info = PlayerReply.parse(reply, for: player) { return .value(info) }
            return .failure(.unreadableState)
        case .notRunning: return .notRunning
        case .failure(let issue): return .failure(issue)
        }
    }

    func pause(_ player: PlayerID) async -> PlayerResult<Void> { await acknowledge("pause", on: player) }
    func play(_ player: PlayerID) async -> PlayerResult<Void> { await acknowledge("play", on: player) }

    private func acknowledge(_ command: String, on player: PlayerID) async -> PlayerResult<Void> {
        switch await run("\(command)\nreturn \"ok\"", on: player) {
        case .value(let reply): return reply == "ok" ? .value(()) : .failure(.commandFailed)
        case .notRunning: return .notRunning
        case .failure(let issue): return .failure(issue)
        }
    }

    private func run(_ command: String, on player: PlayerID) async -> PlayerResult<String> {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: Self.execute(command, on: player)) }
        }
    }

    // MARK: Scripts

    private static func target(_ player: PlayerID) -> String {
        switch player {
        case .kaset: return "application \"Kaset\""
        case .spotify: return "application id \"com.spotify.client\""
        case .music: return "application id \"com.apple.Music\""
        }
    }

    /// Kaset returns JSON. Spotify and Music return "state" or "state, id, name, artist"
    /// on separate lines (parsed by `PlayerReply`).
    static func infoCommand(_ player: PlayerID) -> String {
        switch player {
        case .kaset:
            return "get player info"
        case .spotify:
            return """
            set s to (player state as text)
            if s is "stopped" then return s
            set n to ""
            set a to ""
            set tid to ""
            try
                set tid to (id of current track)
            end try
            try
                set n to (name of current track)
            end try
            try
                set a to (artist of current track)
            end try
            return s & linefeed & tid & linefeed & n & linefeed & a
            """
        case .music:
            return """
            set s to (player state as text)
            if s is "stopped" then return s
            set n to ""
            set a to ""
            set tid to ""
            try
                set n to (name of current track)
            end try
            try
                set a to (artist of current track)
            end try
            try
                set tid to (persistent ID of current track)
            end try
            if tid is "" then set tid to n
            return s & linefeed & tid & linefeed & n & linefeed & a
            """
        }
    }

    private static let notRunningMarker = "__not_running__"

    private static func execute(_ command: String, on player: PlayerID) -> PlayerResult<String> {
        let target = target(player)
        let source = """
        if \(target) is running then
            tell \(target)
                with timeout of 5 seconds
                    \(command)
                end timeout
            end tell
        else
            return "\(notRunningMarker)"
        end if
        """
        var error: NSDictionary?
        let reply = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            let number = error["NSAppleScriptErrorNumber"] as? Int
            switch number {
            case -1743: return .failure(.permissionDenied)   // errAEEventNotPermitted
            case -600: return .notRunning                     // procNotFound
            default: return .failure(.commandFailed)
            }
        }
        guard let value = reply?.stringValue else { return .failure(.commandFailed) }
        return value == notRunningMarker ? .notRunning : .value(value)
    }
}
