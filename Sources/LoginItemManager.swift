import os
import ServiceManagement

final class LoginItemManager {
    static let shared = LoginItemManager()
    private let logger = Logger(subsystem: "com.johncioni.codefm", category: "LoginItem")

    var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Bool {
        defer { NotificationCenter.default.post(name: .codeFMLoginItemChanged, object: self) }
        guard enabled != isEnabled else { return true }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            logger.error("Failed to \(enabled ? "register" : "unregister", privacy: .public) login item: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

extension Notification.Name {
    static let codeFMLoginItemChanged = Notification.Name("CodeFMLoginItemChanged")
}
