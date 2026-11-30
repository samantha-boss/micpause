// Renders the real PopoverView in several states, light and dark, to PNG files.
// Usage: preview <output-dir>   (built and run by scripts/preview.sh)
import AppKit
import SwiftUI

MainActor.assumeIsolated {
    guard CommandLine.arguments.count == 2 else { print("usage: preview <output-dir>"); exit(2) }
    let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApp.activate(ignoringOtherApps: true)

    func status(_ build: (inout AppStatus) -> Void) -> AppStatus {
        var s = AppStatus()
        build(&s)
        return s
    }
    let song = PlayerStatus(state: .playing, track: "Midnight City", artist: "M83")
    let scenarios: [(String, AppStatus)] = [
        ("paused-by-micpause", status { $0.micActive = true; $0.ownsPause = true
            $0.player = PlayerStatus(state: .paused, track: "Midnight City", artist: "M83") }),
        ("playing-waiting", status { $0.player = song }),
        ("kaset-not-running", status { $0.player = PlayerStatus(state: .notRunning) }),
        ("disabled", status { $0.enabled = false; $0.player = song }),
        ("permission-denied", status { $0.issue = .permissionDenied; $0.player = PlayerStatus(state: .unknown) }),
        ("mic-unavailable", status { $0.micUnavailable = true; $0.player = song }),
    ]

    for (name, scenario) in scenarios {
        for (appearanceName, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = PopoverView(model: MicPauseModel(previewing: scenario), login: LoginItemController())
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            host.appearance = NSAppearance(named: appearance)
            let size = host.fittingSize
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.backgroundColor = .windowBackgroundColor
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = rep.representation(using: .png, properties: [:])
            try? png?.write(to: outDir.appendingPathComponent("\(name)-\(appearanceName).png"))
            window.orderOut(nil)
        }
    }
    print("wrote previews to \(outDir.path)")
}
