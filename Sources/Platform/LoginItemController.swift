import Foundation
import ServiceManagement

/// Launch at login through Apple's SMAppService.mainApp (no LaunchAgent plist).
/// The system is the source of truth: status is re-read before and after every change.
@MainActor
final class LoginItemController: ObservableObject {
    @Published private(set) var status: SMAppService.Status
    @Published private(set) var message: String?

    private let service = SMAppService.mainApp

    init() {
        status = SMAppService.mainApp.status
        updateMessage()
    }

    /// Shown as "on" when registered, including while the system still wants approval.
    var isOn: Bool { status == .enabled || status == .requiresApproval }
    var needsApproval: Bool { status == .requiresApproval }

    func refresh() {
        status = service.status
        updateMessage()   // also clears a stale error once the user has re-opened the popover
    }

    func set(_ on: Bool) {
        status = service.status
        message = nil
        switch (on, status) {
        case (true, .enabled), (true, .requiresApproval), (false, .notRegistered), (false, .notFound):
            break   // already in the requested state; never register twice
        default:
            do {
                if on { try service.register() } else { try service.unregister() }
            } catch {
                message = "Couldn't \(on ? "enable" : "disable") launch at login: \(error.localizedDescription)"
            }
        }
        status = service.status
        if message == nil { updateMessage() }
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func updateMessage() {
        message = needsApproval ? "Approve MicPause under Login Items in System Settings." : nil
    }
}
