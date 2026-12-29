//  Based on LowBatteryNotifier.swift from chamberneezy/battery-for-keychron (MIT License).

import BatteryKit
import Cocoa
import UserNotifications
import os

/// Posts a notification when a device's battery runs low.
final class LowBatteryNotifier: NSObject, UNUserNotificationCenterDelegate {
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "dev.rrazvan.keychron.battery", category: "LowBatteryNotifier")
    private let alertedKey = "lowBatteryAlerted"
    private let enabledKey = "lowBatteryAlertsEnabled"

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    func start() {
        UNUserNotificationCenter.current().delegate = self
        if isEnabled {
            Task { await requestPermission() }
        }
    }

    func check(_ devices: [Device]) {
        guard isEnabled else { return }
        let stored = UserDefaults.standard.dictionary(forKey: alertedKey) as? [String: Int] ?? [:]
        var policy = LowBatteryPolicy(alerted: stored)
        let low = devices.filter { policy.shouldAlert(for: $0) }
        if policy.alerted != stored {
            UserDefaults.standard.set(policy.alerted, forKey: alertedKey)
        }
        for device in low {
            Task { await post(name: device.name, level: device.level ?? 0) }
        }
    }

    /// Asks for permission and, if there is none, says where to grant it.
    func enable() {
        isEnabled = true
        Task {
            if await !requestPermission() { showPermissionAlert() }
        }
    }

    func sendTest() {
        Task {
            if await requestPermission() {
                await post(name: "Test Device", level: 20)
            } else {
                showPermissionAlert()
            }
        }
    }

    @discardableResult
    private func requestPermission() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            logger.info("🔔 Notifications \(granted ? "allowed" : "denied", privacy: .public)")
            return granted
        } catch {
            logger.error("❌ Notification permission failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func post(name: String, level: Int) async {
        let content = UNMutableNotificationContent()
        content.title = "\(name) battery low"
        content.body = "\(level)% remaining. Charge it soon."
        content.sound = .default

        do {
            // Same identifier per device: the 10% alert replaces the 20% one
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "low-battery-\(name)", content: content, trigger: nil))
            logger.info("🔔 Low battery notification sent for \(name, privacy: .public) at \(level)%")
        } catch {
            logger.error("❌ Low battery notification failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func showPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = "Notifications are turned off"
        alert.informativeText = "Allow notifications for KeychronBattery in System Settings to get low battery alerts."
        alert.addButton(withTitle: "Open Notification Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // Show the banner even while the app counts as active
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
