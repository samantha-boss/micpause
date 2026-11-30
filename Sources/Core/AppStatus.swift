import Foundation

struct PlayerStatus: Equatable {
    enum State: Equatable { case unknown, notRunning, playing, paused, stopped }

    var state: State = .unknown
    var track: String?
    var artist: String?

    init(state: State = .unknown, track: String? = nil, artist: String? = nil) {
        self.state = state
        self.track = track
        self.artist = artist
    }

    init(_ info: PlayerInfo) {
        let state: State = info.isPlaying ? .playing : (info.isPaused ? .paused : .stopped)
        self.init(state: state, track: info.currentTrack?.name, artist: info.currentTrack?.artist)
    }
}

enum Health: Equatable { case healthy, disabled, attention }

enum NoticeAction: Equatable { case openAutomationSettings }

struct Notice: Equatable {
    let text: String
    let action: NoticeAction?
}

/// Everything the UI and the menu bar icon need, as plain values.
struct AppStatus: Equatable {
    var enabled = true
    var micActive = false
    var micUnavailable = false
    var ownsPause = false
    var player = PlayerStatus()
    var issue: PlaybackIssue?

    var health: Health {
        if !enabled { return .disabled }
        if issue != nil || micUnavailable { return .attention }
        return .healthy
    }

    /// Monochrome template symbol for the menu bar.
    var menuSymbol: String {
        switch health {
        case .disabled: return "mic.slash"
        case .attention: return "exclamationmark.circle"
        case .healthy:
            if ownsPause { return "pause.circle" }
            if micActive { return "mic.fill" }
            return "mic"
        }
    }

    var headline: String {
        switch health {
        case .disabled: return "Auto pause is off"
        case .attention: return "Needs attention"
        case .healthy:
            if ownsPause { return "Kaset paused for microphone" }
            if micActive { return "Microphone active" }
            return "Waiting for microphone"
        }
    }

    var playerStateText: String {
        switch player.state {
        case .unknown: return issue == nil ? "Checking…" : "Status unavailable"
        case .notRunning: return "Not running"
        case .playing: return "Playing"
        case .paused: return ownsPause ? "Paused by MicPause" : "Paused"
        case .stopped: return "Not playing"
        }
    }

    var nowPlayingText: String? {
        let parts = [player.track, player.artist].compactMap { $0 }.filter { !$0.isEmpty }
        guard player.state == .playing || player.state == .paused, !parts.isEmpty else { return nil }
        return parts.joined(separator: " — ")
    }

    /// Short, actionable messages. Empty when everything is fine.
    var notices: [Notice] {
        var result: [Notice] = []
        if enabled && micUnavailable {
            result.append(Notice(
                text: "Microphone status is unavailable. Music won't resume until it recovers.",
                action: nil))
        }
        switch issue {
        case .permissionDenied:
            result.append(Notice(
                text: "MicPause isn't allowed to control Kaset. Turn it on under Automation.",
                action: .openAutomationSettings))
        case .commandFailed:
            result.append(Notice(
                text: "Kaset didn't respond. MicPause will try again on the next microphone use.",
                action: nil))
        case .unreadableState:
            result.append(Notice(text: "Couldn't read Kaset's playback state.", action: nil))
        case nil:
            if player.state == .notRunning {
                result.append(Notice(text: "Start Kaset to use auto pause.", action: nil))
            }
        }
        return result
    }
}
