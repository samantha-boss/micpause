import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate      // NSApplication.delegate is weak; `delegate` lives until run() returns
    app.setActivationPolicy(.accessory)
    app.run()
}
