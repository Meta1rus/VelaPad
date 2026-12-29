import AppKit
import ServiceManagement

// Use the login item owned by the signed bundle. There is no second daemon
// or saved "enabled" preference that can override a choice in System Settings.
@MainActor enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static func setEnabled(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        switch (enabled, service.status) {
        case (true, .enabled), (true, .requiresApproval), (false, .notRegistered), (false, .notFound):
            return
        case (true, _): try service.register()
        case (false, _): try service.unregister()
        }
    }

    static func change(_ enabled: Bool, for app: App) {
        do {
            try setEnabled(enabled)
            if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch { app.pad.alert(error.localizedDescription) }
    }

    static func report() -> String {
        switch status {
        case .enabled: return "enabled"
        case .notRegistered: return "not registered"
        case .requiresApproval: return "requires approval"
        case .notFound: return "not found"
        @unknown default: return "unknown"
        }
    }

    static func background(event: NSAppleEventDescriptor?, arguments: [String]) -> Bool {
        arguments.contains("--background") ||
            event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}
