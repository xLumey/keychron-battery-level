import Cocoa
import ServiceManagement

/// Tells the user that macOS didn't change the login item, and where to do it by hand.
enum LoginItemAlert {
    static func make(enabling: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = enabling ? "Couldn’t turn on Launch at Login" : "Couldn’t turn off Launch at Login"
        alert.informativeText = enabling
            ? "macOS didn’t allow it. You can add or allow KeychronBattery yourself in System Settings under General > Login Items."
            : "macOS didn’t allow it. You can remove KeychronBattery yourself in System Settings under General > Login Items."
        alert.addButton(withTitle: "Open Login Items")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    static func show(enabling: Bool) {
        // A menu bar app isn't active, so the alert would open behind other windows
        NSApp.activate()
        if make(enabling: enabling).runModal() == .alertFirstButtonReturn {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
