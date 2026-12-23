import Combine
import Foundation
import ServiceManagement

/// "Open at login" state. macOS owns the truth, so nothing is stored here.
@MainActor
final class SettingsLoginItem: ObservableObject {
    @Published private(set) var status: SMAppService.Status = SMAppService.mainApp.status
    @Published private(set) var errorText: String?

    /// True only when macOS will really open the app at login.
    var isOn: Bool { status == .enabled }
    var needsApproval: Bool { status == .requiresApproval }

    /// The user can change this in System Settings at any time, so re-read it when the window appears.
    func refresh() {
        status = SMAppService.mainApp.status
    }

    func setEnabled(_ enabled: Bool) {
        errorText = nil
        refresh()
        if enabled && needsApproval {
            openSystemSettings()
            return
        }
        guard enabled != isOn else { return }

        var failure: String?
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            failure = error.localizedDescription
        }
        refresh()
        // register() can throw just because approval is needed; the window explains that case itself.
        if !(enabled && needsApproval) { errorText = failure }
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
