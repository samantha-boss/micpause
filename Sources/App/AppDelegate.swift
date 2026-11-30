import AppKit
import Combine
import SwiftUI

/// AppKit lifecycle: status item, popover, graceful termination.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = MicPauseModel()
    private let login = LoginItemController()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var cancellables = Set<AnyCancellable>()
    private var sigterm: DispatchSourceSignal?
    private enum ReleaseState { case idle, releasing, done }
    private var releaseState = ReleaseState.idle

    func applicationDidFinishLaunching(_ notification: Notification) {
        let host = NSHostingController(rootView: PopoverView(model: model, login: login))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = self

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover)
        }
        model.$status
            .sink { [weak self] in self?.updateStatusItem($0) }
            .store(in: &cancellables)

        // `kill -TERM` (used by the installer) quits gracefully, so a pause we own is released.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        sigterm = source

        model.start()
    }

    // MARK: Status item

    private func updateStatusItem(_ status: AppStatus) {
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: status.menuSymbol, accessibilityDescription: status.headline)
        image?.isTemplate = true
        button.image = image
        button.toolTip = "MicPause: \(status.headline)"
        button.setAccessibilityLabel("MicPause: \(status.headline)")
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            login.refresh()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // MARK: NSPopoverDelegate

    func popoverWillShow(_ notification: Notification) { model.popoverVisibilityChanged(true) }
    func popoverDidClose(_ notification: Notification) { model.popoverVisibilityChanged(false) }

    // MARK: Termination

    /// Give back a pause we own (after the usual ownership checks) before exiting.
    ///
    /// Not `.terminateLater`: that waits in a run-loop mode that does not service the main
    /// dispatch queue, so the async release (and any timeout) would never run and Quit
    /// would hang. Instead cancel, release on the normal run loop, then terminate again.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch releaseState {
        case .done:
            return .terminateNow
        case .releasing:
            return .terminateCancel
        case .idle:
            guard model.needsReleaseBeforeQuit else { return .terminateNow }
            releaseState = .releasing
            popover.performClose(nil)
            Task {
                await model.prepareToTerminate()
                finishTerminating()
            }
            // Never hang on a stuck Kaset (each AppleScript call times out after 5 s).
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.finishTerminating() }
            return .terminateCancel
        }
    }

    private func finishTerminating() {
        guard releaseState != .done else { return }
        releaseState = .done
        NSApp.terminate(nil)
    }
}
