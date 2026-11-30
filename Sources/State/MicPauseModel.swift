import AppKit
import Foundation
import os

/// Application state and the pause/resume policy. UI-free: the popover and the menu bar
/// icon both just render `status`.
///
/// When a microphone session starts, every running supported player (Kaset, Spotify, Music)
/// that is playing is paused and remembered. Each is resumed independently, and only if it
/// is still the same process, still paused and on the same track.
@MainActor
final class MicPauseModel: ObservableObject {
    @Published private(set) var status: AppStatus

    private static let enabledKey = "enabled"          // unchanged from 1.0
    private static let failureThreshold = 5            // consecutive unreadable polls
    private static let pollInterval: TimeInterval = 0.2
    private static let refreshInterval: TimeInterval = 2
    private static let permissionBackoff: TimeInterval = 15
    private static let maxResumeAttempts = 3
    private static let resumeRetryInterval: TimeInterval = 2

    private let controller = PlayerController()
    private let defaults = UserDefaults.standard
    private let log = Logger(subsystem: "local.micpause.menubar", category: "playback")

    private var enabled: Bool
    private var tracker = SessionTracker(resumeDelay: 1)
    private var ownerships: [PlayerID: PauseOwnership] = [:]
    private var players: [PlayerID: PlayerStatus] = [:]
    private var issues: [PlayerID: PlaybackIssue] = [:]
    private var unknownCount = 0
    private var resumeAttempts = 0
    private var lastResumeAttempt: TimeInterval = 0
    private var busy = false          // a pause/resume is in flight
    private var refreshing = false    // a display refresh is in flight
    private var lastDeniedProbe: TimeInterval = 0
    private var monitorTimer: Timer?
    private var refreshTimer: Timer?

    init() {
        let enabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        self.enabled = enabled
        status = AppStatus(enabled: enabled)
    }

    /// Fixed status for rendering the UI in previews and screenshots. Never monitors.
    init(previewing status: AppStatus) {
        enabled = status.enabled
        self.status = status
    }

    // MARK: Lifecycle

    /// Starts monitoring. Runs for the life of the app, whether or not the popover is open.
    func start() {
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        monitorTimer = timer
        tick()
    }

    /// True while MicPause is responsible for a pause it has not yet released.
    var ownsPause: Bool { !ownerships.isEmpty }

    /// True if quitting now could leave a player paused: an owned pause, or one in flight.
    var needsReleaseBeforeQuit: Bool { !ownerships.isEmpty || busy }

    /// Releases pauses MicPause owns (using the usual ownership checks) before quitting.
    func prepareToTerminate() async {
        monitorTimer?.invalidate()
        refreshTimer?.invalidate()
        while busy { try? await Task.sleep(nanoseconds: 100_000_000) }   // let an in-flight pause finish
        await resumeOwned()
    }

    // MARK: Settings

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        defaults.set(on, forKey: Self.enabledKey)
        issues.removeAll()
        unknownCount = 0
        tracker.reset()
        if on {
            tick()                              // evaluate the microphone immediately
        } else {
            Task { await resumeOwned() }        // hand back pauses we own
        }
        publish()
    }

    // MARK: Popover visibility (player details are only polled while it is open)

    func popoverVisibilityChanged(_ visible: Bool) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard visible else { return }
        refreshPlayers()
        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPlayers() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    static func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Monitoring

    private func tick() {
        guard enabled, !busy else { return }
        let reading = MicrophoneMonitor.read()
        unknownCount = reading == .unavailable ? min(unknownCount + 1, 1_000) : 0
        let now = ProcessInfo.processInfo.systemUptime
        switch tracker.update(reading, now: now) {
        case .began: runExclusively { await self.pauseIfPlaying() }
        case .ended: runExclusively { await self.resumeOwned() }
        case nil:
            // Retry a resume that failed transiently, or one left behind by a quick
            // off/on toggle while a pause was in flight. Bounded, and only when the mic is quiet.
            if !ownerships.isEmpty, !tracker.inSession, reading == .idle,
               resumeAttempts < Self.maxResumeAttempts,
               now - lastResumeAttempt >= Self.resumeRetryInterval {
                runExclusively { await self.resumeOwned() }
            }
        }
        publish()
    }

    private func runExclusively(_ work: @escaping @MainActor () async -> Void) {
        busy = true
        Task {
            await work()
            busy = false
            publish()
        }
    }

    /// Pauses every running player that is playing, remembering what we paused.
    private func pauseIfPlaying() async {
        resumeAttempts = 0
        for player in PlayerID.allCases {
            guard enabled else { break }   // auto pause was switched off mid-flight
            guard let pid = PlayerController.runningPID(player) else { markNotRunning(player); continue }
            guard let info = await fetchInfo(player), info.isPlaying,
                  let track = info.currentTrack?.id else { continue }
            switch await controller.pause(player) {
            case .value:
                ownerships[player] = PauseOwnership(pid: pid, trackID: track)
                players[player]?.state = .paused
                issues[player] = nil
            case .notRunning: markNotRunning(player)
            case .failure(let failure): issues[player] = failure
            }
        }
        if !enabled { await resumeOwned() }   // auto pause was switched off mid-flight
    }

    /// Resumes only music MicPause paused. Ownership is spent on a definite answer (resumed,
    /// or the user/track/process changed) but kept for a few retries on transient failures.
    private func resumeOwned() async {
        guard !ownerships.isEmpty else { return }
        resumeAttempts += 1
        lastResumeAttempt = ProcessInfo.processInfo.systemUptime
        let canRetry = enabled && resumeAttempts < Self.maxResumeAttempts
        for player in PlayerID.allCases {
            guard let owned = ownerships[player] else { continue }
            guard let pid = PlayerController.runningPID(player) else {
                ownerships[player] = nil
                markNotRunning(player)
                continue
            }
            guard let info = await fetchInfo(player) else {
                if players[player]?.state == .notRunning || !canRetry { ownerships[player] = nil }
                continue
            }
            ownerships[player] = nil
            guard owned.allowsResume(currentPID: pid, info: info) else { continue }
            switch await controller.play(player) {
            case .value: players[player]?.state = .playing; issues[player] = nil
            case .notRunning: markNotRunning(player)
            case .failure(let failure):
                issues[player] = failure
                if canRetry { ownerships[player] = owned }
            }
        }
    }

    /// Reads a player's info and records what it learned (state, or the reason it failed).
    private func fetchInfo(_ player: PlayerID) async -> PlayerInfo? {
        switch await controller.info(player) {
        case .value(let info):
            issues[player] = nil
            players[player] = PlayerStatus(info, player: player)
            return info
        case .notRunning:
            markNotRunning(player)
            return nil
        case .failure(let failure):
            issues[player] = failure
            players[player] = PlayerStatus(state: .unknown, name: player.displayName)
            return nil
        }
    }

    private func markNotRunning(_ player: PlayerID) {
        players[player] = PlayerStatus(state: .notRunning, name: player.displayName)
        issues[player] = nil   // a player that isn't running can't be a problem; it is re-detected on next contact
    }

    // MARK: Display refresh

    /// Refreshes what the popover shows. Only running players are contacted (so no
    /// permission prompt for a player you don't use), and a denied player is re-probed at
    /// most every 15 s.
    private func refreshPlayers() {
        guard !busy, !refreshing else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var targets: [PlayerID] = []
        var probedDenied = false
        for player in PlayerID.allCases {
            guard PlayerController.runningPID(player) != nil else { markNotRunning(player); continue }
            if issues[player] == .permissionDenied {
                guard now - lastDeniedProbe >= Self.permissionBackoff else { continue }
                probedDenied = true
            }
            targets.append(player)
        }
        if probedDenied { lastDeniedProbe = now }
        guard !targets.isEmpty else { publish(); return }
        refreshing = true
        Task {
            for player in targets { _ = await fetchInfo(player) }
            refreshing = false
            publish()
        }
    }

    private func publish() {
        // Permission problems first (most actionable), then others, in player order.
        let issue = PlayerID.allCases.compactMap { id in issues[id].map { PlayerIssue(player: id, kind: $0) } }
            .min { ($0.kind == .permissionDenied ? 0 : 1) < ($1.kind == .permissionDenied ? 0 : 1) }
        let next = AppStatus(
            enabled: enabled,
            micActive: enabled && tracker.inSession,
            micUnavailable: unknownCount >= Self.failureThreshold,
            ownsPause: !ownerships.isEmpty,
            player: PlayerStatus.displayed(players, owned: Set(ownerships.keys)),
            issue: issue)
        guard next != status else { return }
        if next.issue != status.issue {
            log.notice("playback issue changed: \(String(describing: next.issue), privacy: .public)")
        }
        status = next
    }
}
