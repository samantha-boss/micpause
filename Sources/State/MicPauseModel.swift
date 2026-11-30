import AppKit
import Foundation
import os

/// Application state and the pause/resume policy. UI-free: the popover and the menu bar
/// icon both just render `status`.
@MainActor
final class MicPauseModel: ObservableObject {
    @Published private(set) var status: AppStatus

    private static let enabledKey = "enabled"          // unchanged from 1.0
    private static let failureThreshold = 5            // consecutive unreadable polls
    private static let pollInterval: TimeInterval = 0.2
    private static let refreshInterval: TimeInterval = 2
    private static let permissionBackoff: TimeInterval = 15

    private let controller = KasetController()
    private let defaults = UserDefaults.standard
    private let log = Logger(subsystem: "local.micpause.menubar", category: "playback")

    private var enabled: Bool
    private var tracker = SessionTracker(resumeDelay: 1)
    private var ownership: PauseOwnership?
    private var player = PlayerStatus()
    private var issue: PlaybackIssue?
    private var unknownCount = 0
    private static let maxResumeAttempts = 3
    private static let resumeRetryInterval: TimeInterval = 2
    private var resumeAttempts = 0
    private var lastResumeAttempt: TimeInterval = 0
    private var busy = false          // a pause/resume is in flight
    private var refreshing = false    // a display refresh is in flight
    private var lastRefresh: TimeInterval = 0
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
    var ownsPause: Bool { ownership != nil }

    /// True if quitting now could leave Kaset paused: an owned pause, or one in flight.
    var needsReleaseBeforeQuit: Bool { ownership != nil || busy }

    /// Releases a pause MicPause owns (using the usual ownership checks) before quitting.
    func prepareToTerminate() async {
        monitorTimer?.invalidate()
        refreshTimer?.invalidate()
        while busy { try? await Task.sleep(nanoseconds: 100_000_000) }   // let an in-flight pause finish
        await resumeIfOwned()
    }

    // MARK: Settings

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        defaults.set(on, forKey: Self.enabledKey)
        issue = nil
        unknownCount = 0
        tracker.reset()
        if on {
            tick()                              // evaluate the microphone immediately
        } else {
            Task { await resumeIfOwned() }      // hand back a pause we own
        }
        publish()
    }

    // MARK: Popover visibility (player details are only polled while it is open)

    func popoverVisibilityChanged(_ visible: Bool) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard visible else { return }
        refreshPlayer()
        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPlayer() }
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
        case .ended: runExclusively { await self.resumeIfOwned() }
        case nil:
            // Retry a resume that failed transiently, or one left behind by a quick
            // off/on toggle while a pause was in flight. Bounded, and only when the mic is quiet.
            if ownership != nil, !tracker.inSession, reading == .idle,
               resumeAttempts < Self.maxResumeAttempts,
               now - lastResumeAttempt >= Self.resumeRetryInterval {
                runExclusively { await self.resumeIfOwned() }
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

    private func pauseIfPlaying() async {
        guard let pid = KasetController.runningPID() else { markNotRunning(); return }
        guard let info = await fetchInfo(), info.isPlaying,
              let track = info.currentTrack?.videoId else { return }
        switch await controller.pause() {
        case .value:
            ownership = PauseOwnership(pid: pid, trackID: track)
            resumeAttempts = 0
            player.state = .paused
            issue = nil
            if !enabled { await resumeIfOwned() }   // auto pause was switched off mid-flight
        case .notRunning: markNotRunning()
        case .failure(let failure): issue = failure
        }
    }

    /// Resumes only music MicPause paused. Ownership is spent on a definite answer (resumed,
    /// or the user/track/process changed) but kept for a few retries on transient failures.
    private func resumeIfOwned() async {
        guard let owned = ownership else { return }
        resumeAttempts += 1
        lastResumeAttempt = ProcessInfo.processInfo.systemUptime
        let canRetry = enabled && resumeAttempts < Self.maxResumeAttempts
        guard let pid = KasetController.runningPID() else {
            ownership = nil
            markNotRunning()
            return
        }
        guard let info = await fetchInfo() else {
            if player.state == .notRunning || !canRetry { ownership = nil }
            return
        }
        ownership = nil
        guard owned.allowsResume(currentPID: pid, info: info) else { return }
        switch await controller.play() {
        case .value: player.state = .playing; issue = nil
        case .notRunning: markNotRunning()
        case .failure(let failure):
            issue = failure
            if canRetry { ownership = owned }
        }
    }

    /// Reads player info and records what it learned (state, or the reason it failed).
    private func fetchInfo() async -> PlayerInfo? {
        switch await controller.info() {
        case .value(let info):
            issue = nil
            player = PlayerStatus(info)
            return info
        case .notRunning:
            markNotRunning()
            return nil
        case .failure(let failure):
            issue = failure
            player.state = .unknown
            return nil
        }
    }

    private func markNotRunning() {
        player = PlayerStatus(state: .notRunning)
        if issue != .permissionDenied { issue = nil }
    }

    // MARK: Display refresh

    private func refreshPlayer() {
        guard !busy, !refreshing else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if issue == .permissionDenied, now - lastRefresh < Self.permissionBackoff { return }
        guard KasetController.runningPID() != nil else { markNotRunning(); publish(); return }
        lastRefresh = now
        refreshing = true
        Task {
            _ = await fetchInfo()
            refreshing = false
            publish()
        }
    }

    private func publish() {
        let next = AppStatus(
            enabled: enabled,
            micActive: enabled && tracker.inSession,
            micUnavailable: unknownCount >= Self.failureThreshold,
            ownsPause: ownership != nil,
            player: player,
            issue: issue)
        guard next != status else { return }
        if next.issue != status.issue {
            log.notice("playback issue changed: \(String(describing: next.issue), privacy: .public)")
        }
        status = next
    }
}
