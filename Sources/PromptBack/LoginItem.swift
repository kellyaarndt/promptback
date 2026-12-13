import Foundation
import ServiceManagement

/// Opens PromptBack when you log in, using macOS's login items (System Settings > General >
/// Login Items). Turned on once by default; the Settings toggle changes it after that.
final class LoginItem: ObservableObject {
    static let shared = LoginItem()

    @Published private(set) var isEnabled = false
    @Published private(set) var needsApproval = false
    @Published private(set) var error: String?

    private let defaultAppliedKey = "loginItemDefaultApplied"

    private init() {
        refresh()
        if !UserDefaults.standard.bool(forKey: defaultAppliedKey) {
            UserDefaults.standard.set(true, forKey: defaultAppliedKey)
            set(true)
        }
    }

    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        needsApproval = status == .requiresApproval
    }

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch {
            self.error = "Couldn't change the login item: \(error.localizedDescription)"
        }
        refresh()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
