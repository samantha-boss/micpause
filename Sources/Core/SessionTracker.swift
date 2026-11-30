import Foundation

/// One reading of "is any process capturing audio input?".
enum MicReading: Equatable {
    case active
    case idle
    /// Core Audio could not tell. Never treated as "released".
    case unavailable
}

/// Turns a stream of microphone readings into "session began" / "session ended" events.
/// A session ends only after `resumeDelay` seconds of continuous silence on every input,
/// so several simultaneous microphone users keep one session alive.
struct SessionTracker {
    enum Event: Equatable { case began, ended }

    let resumeDelay: TimeInterval
    private(set) var inSession = false
    private var idleSince: TimeInterval?

    init(resumeDelay: TimeInterval = 1) {
        self.resumeDelay = resumeDelay
    }

    mutating func update(_ reading: MicReading, now: TimeInterval) -> Event? {
        switch reading {
        case .unavailable:
            // Unknown is not "released": restart the idle countdown.
            idleSince = nil
            return nil
        case .active:
            idleSince = nil
            guard !inSession else { return nil }
            inSession = true
            return .began
        case .idle:
            guard inSession else { return nil }
            let start = idleSince ?? now
            idleSince = start
            guard now - start >= resumeDelay else { return nil }
            inSession = false
            idleSince = nil
            return .ended
        }
    }

    mutating func reset() {
        inSession = false
        idleSince = nil
    }
}
