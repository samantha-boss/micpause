import Foundation

struct PlayerStatus: Equatable {
    enum State: Equatable { case unknown, notRunning, playing, paused, stopped }

    var state: State = .unknown
    var name: String?
    var track: String?
    var artist: String?

    init(state: State = .unknown, name: String? = nil, track: String? = nil, artist: String? = nil) {
        self.state = state
        self.name = name
        self.track = track
        self.artist = artist
    }

    init(_ info: PlayerInfo, player: PlayerID) {
        let state: State = info.isPlaying ? .playing : (info.isPaused ? .paused : .stopped)
        self.init(state: state, name: player.displayName,
                  track: info.currentTrack?.name, artist: info.currentTrack?.artist)
    }

    /// The one player the popover shows when several are running: the one MicPause paused,
    /// else one that is playing, else paused, stopped, unknown, and finally "not running".
    static func displayed(_ players: [PlayerID: PlayerStatus], owned: Set<PlayerID>) -> PlayerStatus {
        func rank(_ id: PlayerID, _ status: PlayerStatus) -> Int {
            if owned.contains(id) { return 0 }
            switch status.state {
            case .playing: return 1
            case .paused: return 2
            case .stopped: return 3
            case .unknown: return 4
            case .notRunning: return 5
            }
        }
        let order = PlayerID.allCases
        let best = players.min { a, b in
            let (ra, rb) = (rank(a.key, a.value), rank(b.key, b.value))
            return ra != rb ? ra < rb : order.firstIndex(of: a.key)! < order.firstIndex(of: b.key)!
        }
        guard let best else { return PlayerStatus() }
        var result = best.value
        if result.state == .notRunning { result.name = nil }   // none running: show a generic row
        return result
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
    var issue: PlayerIssue?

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
            if ownsPause { return "\(player.name ?? "Music") paused for microphone" }
            if micActive { return "Microphone active" }
            return "Waiting for microphone"
        }
    }

    var playerName: String { player.name ?? "No player" }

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
        if let issue {
            let name = issue.player.displayName
            switch issue.kind {
            case .permissionDenied:
                result.append(Notice(
                    text: "MicPause isn't allowed to control \(name). Turn it on under Automation.",
                    action: .openAutomationSettings))
            case .commandFailed:
                result.append(Notice(
                    text: "\(name) didn't respond. MicPause will try again on the next microphone use.",
                    action: nil))
            case .unreadableState:
                result.append(Notice(text: "Couldn't read \(name)'s playback state.", action: nil))
            }
        } else if player.state == .notRunning {
            result.append(Notice(text: "Start Kaset, Spotify or Music to use auto pause.", action: nil))
        }
        return result
    }
}
