import AppKit
import Foundation

enum KasetResult<Value> {
    case value(Value)
    case notRunning
    case failure(PlaybackIssue)
}

/// Talks to Kaset through its native AppleScript commands.
///
/// All AppleScript runs on one serial queue, so the main thread (UI and the 200 ms
/// microphone poll) is never blocked by a slow or unresponsive Kaset, and NSAppleScript
/// is never used from two threads at once. Kaset is never launched: every script is
/// guarded by `application "Kaset" is running`.
final class KasetController: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.micpause.kaset", qos: .userInitiated)

    /// PID of the running Kaset, if any. Call on the main thread.
    static func runningPID() -> pid_t? {
        NSWorkspace.shared.runningApplications.first { $0.localizedName == "Kaset" }?.processIdentifier
    }

    func info() async -> KasetResult<PlayerInfo> {
        let result = await run("get player info")
        switch result {
        case .value(let json):
            do { return .value(try JSONDecoder().decode(PlayerInfo.self, from: Data(json.utf8))) }
            catch { return .failure(.unreadableState) }
        case .notRunning: return .notRunning
        case .failure(let issue): return .failure(issue)
        }
    }

    func pause() async -> KasetResult<Void> { await acknowledge("pause") }
    func play() async -> KasetResult<Void> { await acknowledge("play") }

    private func acknowledge(_ command: String) async -> KasetResult<Void> {
        switch await run("\(command)\nreturn \"ok\"") {
        case .value(let reply): return reply == "ok" ? .value(()) : .failure(.commandFailed)
        case .notRunning: return .notRunning
        case .failure(let issue): return .failure(issue)
        }
    }

    private func run(_ command: String) async -> KasetResult<String> {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: Self.execute(command)) }
        }
    }

    private static let notRunningMarker = "__not_running__"

    private static func execute(_ command: String) -> KasetResult<String> {
        let source = """
        if application "Kaset" is running then
            tell application "Kaset"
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
