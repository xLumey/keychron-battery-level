import BatteryKit
import Foundation
import IOKit.hid
import os

/// Reads the battery of a Keychron Ultra 8K keyboard through its Ultra-Link 8K
/// receiver. Sends two read-only queries; never changes settings or firmware.
final class DongleBatteryMonitor {
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "dev.rrazvan.keychron.battery", category: "DongleBatteryMonitor")
    private let queue = DispatchQueue(label: "dev.rrazvan.keychron.battery.dongle", qos: .utility)
    private var tracker = UltraLinkTracker()
    private var schedule = UltraLinkSchedule()
    private var isPolling = false
    private var manager: IOHIDManager?

    /// Watches for the receiver being plugged in or out, and checks every minute
    /// whether a keyboard has connected to it.
    func start() {
        let manager = UltraLinkReceiver.makeManager()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let changed: IOHIDDeviceCallback = { context, _, _, _ in
            guard let context else { return }
            let monitor = Unmanaged<DongleBatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            // A receiver needs a moment after being plugged in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { monitor.requestBatteryUpdate() }
        }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, changed, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, changed, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        self.manager = manager

        let timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.requestBatteryUpdate()
        }
        timer.tolerance = 5

        requestBatteryUpdate()
    }

    func requestBatteryUpdate(isManual: Bool = false) {
        guard !isPolling else { return }
        isPolling = true
        let current = schedule
        // Waiting for replies blocks, so it stays off the main thread
        queue.async { [weak self] in
            var schedule = current
            let polls = UltraLinkReceiver.poll(schedule: &schedule, isManual: isManual)
            let updated = schedule
            DispatchQueue.main.async { self?.finish(polls, updated) }
        }
    }

    private func finish(_ polls: [UltraLinkPoll]?, _ updated: UltraLinkSchedule) {
        isPolling = false
        schedule = updated
        logger.info("📶 Receiver: \(polls.map { String(describing: $0) } ?? "not available", privacy: .public)")
        for reading in tracker.readings(from: polls, now: Date()) {
            NotificationCenter.default.post(name: .didUpdateBatteryReading, object: reading)
        }
    }
}

/// Blocking raw HID access to the receiver. Opened per poll and never seized, so
/// Keychron Launcher can keep using it.
nonisolated enum UltraLinkReceiver {
    private final class Inbox {
        var reports: [[UInt8]] = []
    }

    static func makeManager() -> IOHIDManager {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: UltraLinkProtocol.vendorID,
            kIOHIDProductIDKey: UltraLinkProtocol.receiverProductID,
            kIOHIDPrimaryUsagePageKey: UltraLinkProtocol.usagePage,
            kIOHIDPrimaryUsageKey: UltraLinkProtocol.usage
        ] as CFDictionary)
        return manager
    }

    /// nil if no receiver could be opened.
    static func poll(schedule: inout UltraLinkSchedule, isManual: Bool) -> [UltraLinkPoll]? {
        let devices = IOHIDManagerCopyDevices(makeManager()) as? Set<IOHIDDevice> ?? []
        let results = devices.compactMap { poll(device: $0, schedule: &schedule, isManual: isManual) }
        return results.isEmpty ? nil : results.flatMap { $0 }
    }

    private static func poll(device: IOHIDDevice, schedule: inout UltraLinkSchedule, isManual: Bool) -> [UltraLinkPoll]? {
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess,
              let runLoop = CFRunLoopGetCurrent() else { return nil }

        let inbox = Inbox()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: UltraLinkProtocol.reportLength)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, UltraLinkProtocol.reportLength, { context, _, _, _, _, report, length in
            guard let context else { return }
            Unmanaged<Inbox>.fromOpaque(context).takeUnretainedValue()
                .reports.append(Array(UnsafeBufferPointer(start: report, count: length)))
        }, Unmanaged.passUnretained(inbox).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)

        defer {
            IOHIDDeviceUnscheduleFromRunLoop(device, runLoop, CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
            buffer.deallocate()
        }

        guard let slots = ask(device, inbox, UltraLinkProtocol.slotsRequest, UltraLinkProtocol.slots) else { return [] }
        return slots
            .filter { UltraLinkProtocol.keyboardName(productID: $0.productID) != nil }
            .map { slot in
                guard schedule.shouldAsk(slot, now: Date(), isManual: isManual),
                      let reply = ask(device, inbox, UltraLinkProtocol.batteryRequest, UltraLinkProtocol.battery) else {
                    return UltraLinkPoll(productID: slot.productID, isConnected: slot.isConnected, reply: nil)
                }
                schedule.replied(productID: slot.productID, now: Date())
                return UltraLinkPoll(productID: slot.productID, reply: reply)
            }
    }

    /// Sends a request and returns the first reply `parse` accepts. Tries twice,
    /// because an idle radio link can swallow the first request.
    private static func ask<Reply>(_ device: IOHIDDevice, _ inbox: Inbox, _ request: [UInt8], _ parse: ([UInt8]) -> Reply?) -> Reply? {
        for _ in 0..<2 {
            inbox.reports.removeAll()
            guard IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, request, request.count) == kIOReturnSuccess else { continue }

            let deadline = Date().addingTimeInterval(0.5)
            while Date() < deadline {
                CFRunLoopRunInMode(.defaultMode, 0.05, true)
                if let reply = inbox.reports.lazy.compactMap(parse).first { return reply }
            }
        }
        return nil
    }
}
