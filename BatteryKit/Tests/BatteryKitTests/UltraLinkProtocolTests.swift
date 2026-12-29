import Foundation
import Testing
@testable import BatteryKit

private func report(_ bytes: UInt8...) -> [UInt8] {
    bytes + [UInt8](repeating: 0, count: 32 - bytes.count)
}

private let iso = 0x1261
private let id = "ultralink-4705"
private let name = "Keychron Q6 Ultra 8K"
private let start = Date(timeIntervalSince1970: 0)

@Test func requestsAreFullReports() {
    #expect(UltraLinkProtocol.slotsRequest == report(0xB2))
    #expect(UltraLinkProtocol.batteryRequest == report(0xA7, 0x31))
}

@Test func parsesSleepingKeyboardSlot() {
    // Captured from an Ultra-Link 8K with a Q6 Ultra 8K ISO that was not connected
    let slots = UltraLinkProtocol.slots(from: report(0xB2, 0x01, 0x34, 0x34, 0x61, 0x12, 0x00))
    #expect(slots == [.init(productID: iso, isConnected: false)])
}

@Test func parsesSeveralSlots() {
    let slots = UltraLinkProtocol.slots(from: report(0xB2, 0x03, 0x34, 0x34, 0x49, 0xD0, 1, 0x34, 0x34, 0x61, 0x12, 1))
    #expect(slots == [.init(productID: 0xD049, isConnected: true), .init(productID: iso, isConnected: true)])
    #expect(UltraLinkProtocol.keyboardName(productID: 0xD049) == nil)
}

@Test func rejectsForeignOrShortSlotReports() {
    #expect(UltraLinkProtocol.slots(from: report(0xA7, 0x31)) == nil)
    #expect(UltraLinkProtocol.slots(from: [0xB2, 0x01]) == nil)
}

@Test func parsesBatteryReplies() {
    #expect(UltraLinkProtocol.battery(from: report(0xA7, 0x31, 47, 1)) == .level(47, isCharging: true))
    #expect(UltraLinkProtocol.battery(from: report(0xA7, 0x31, 100, 0)) == .level(100, isCharging: false))
    #expect(UltraLinkProtocol.battery(from: report(0xA7, 0x31)) == .unsupported)
}

@Test func rejectsInvalidBatteryReplies() {
    // "Unknown command", sent to another app talking to the same receiver
    #expect(UltraLinkProtocol.battery(from: report(0xFF, 0x31)) == nil)
    #expect(UltraLinkProtocol.battery(from: report(0xA7, 0x31, 101, 0)) == nil)
    #expect(UltraLinkProtocol.battery(from: report(0xA7, 0x31, 50, 2)) == nil)
    #expect(UltraLinkProtocol.battery(from: report(0xA7, 0x0D, 47, 1)) == nil)
    #expect(UltraLinkProtocol.battery(from: []) == nil)
}

@Test func keepsLevelWhileAsleepThenDisconnects() {
    var tracker = UltraLinkTracker()
    let awake = tracker.readings(from: [.init(productID: iso, reply: .level(59, isCharging: true))], now: start)
    #expect(awake == [BatteryReading(id: id, name: name, level: 59, isCharging: true)])

    let asleep = [UltraLinkPoll(productID: iso, isConnected: false, reply: nil)]
    // The charging state is not kept: nobody knows whether the cable is still in
    #expect(tracker.readings(from: asleep, now: start + 60) == [BatteryReading(id: id, name: name, level: 59, isHeld: true)])
    #expect(tracker.readings(from: asleep, now: start + 1799).isEmpty)
    #expect(tracker.readings(from: asleep, now: start + 1800) == [BatteryReading(id: id, name: name, level: nil)])
    #expect(tracker.readings(from: asleep, now: start + 3600).isEmpty)
}

@Test func unpluggedReceiverDisconnectsAtOnce() {
    var tracker = UltraLinkTracker()
    _ = tracker.readings(from: [.init(productID: iso, reply: .level(59, isCharging: false))], now: start)
    #expect(tracker.readings(from: nil, now: start + 1) == [BatteryReading(id: id, name: name, level: nil)])
}

@Test func stockFirmwareIsReportedWithoutLevel() {
    var tracker = UltraLinkTracker()
    let readings = tracker.readings(from: [.init(productID: iso, reply: .unsupported)], now: start)
    #expect(readings == [BatteryReading(id: id, name: name, level: nil, lacksBatteryReport: true)])

    var store = DeviceStore()
    readings.forEach { store.apply($0) }
    #expect(store.visibleDevices == [Device(id: id, name: name, level: nil, lacksBatteryReport: true)])

    // A Bluetooth level for the same keyboard wins and stays a single row
    store.apply(BatteryReading(id: "ble", name: name, level: 80))
    #expect(store.visibleDevices.map(\.level) == [80])
}

@Test func emptyReplyAfterALevelKeepsTheLevel() {
    var tracker = UltraLinkTracker()
    _ = tracker.readings(from: [.init(productID: iso, reply: .level(59, isCharging: false))], now: start)
    #expect(tracker.readings(from: [.init(productID: iso, reply: .unsupported)], now: start + 1).isEmpty)
}

@Test func unknownDevicesAndSilentKeyboardsAreIgnored() {
    var tracker = UltraLinkTracker()
    let polls = [UltraLinkPoll(productID: 0xD049, reply: .level(50, isCharging: false)), UltraLinkPoll(productID: iso, reply: nil)]
    #expect(tracker.readings(from: polls, now: start).isEmpty)
}

@Test func asksConnectedKeyboardEveryFiveMinutes() {
    var schedule = UltraLinkSchedule()
    let slot = UltraLinkProtocol.Slot(productID: iso, isConnected: true)
    let first = schedule.shouldAsk(slot, now: start, isManual: false)
    let withoutAnswer = schedule.shouldAsk(slot, now: start + 60, isManual: false)
    schedule.replied(productID: iso, now: start + 60)
    let tooEarly = schedule.shouldAsk(slot, now: start + 120, isManual: false)
    let manual = schedule.shouldAsk(slot, now: start + 120, isManual: true)
    let due = schedule.shouldAsk(slot, now: start + 360, isManual: false)
    #expect([first, withoutAnswer, tooEarly, manual, due] == [true, true, false, true, true])
}

@Test func asksAgainAsSoonAsKeyboardReconnects() {
    var schedule = UltraLinkSchedule()
    schedule.replied(productID: iso, now: start)
    let gone = schedule.shouldAsk(.init(productID: iso, isConnected: false), now: start + 60, isManual: true)
    let back = schedule.shouldAsk(.init(productID: iso, isConnected: true), now: start + 120, isManual: false)
    #expect(!gone)
    #expect(back)
}

@Test func bluetoothReplacesTheLevelHeldAfterSwitchingOver() {
    var tracker = UltraLinkTracker()
    var store = DeviceStore()
    tracker.readings(from: [.init(productID: iso, reply: .level(90, isCharging: false))], now: start).forEach { store.apply($0) }
    store.apply(BatteryReading(id: "ble", name: name, level: 85))
    #expect(store.visibleDevices.map(\.level) == [90])

    let gone = [UltraLinkPoll(productID: iso, isConnected: false, reply: nil)]
    tracker.readings(from: gone, now: start + 60).forEach { store.apply($0) }
    #expect(store.visibleDevices.map(\.level) == [85])

    // Back on the receiver, with Bluetooth gone
    store.apply(BatteryReading(id: "ble", name: name, level: nil))
    #expect(store.visibleDevices.map(\.level) == [90])
    tracker.readings(from: [.init(productID: iso, reply: .level(84, isCharging: false))], now: start + 120).forEach { store.apply($0) }
    #expect(store.visibleDevices == [Device(id: id, name: name, level: 84)])
}

@Test func notDueKeyboardStaysCurrent() {
    var tracker = UltraLinkTracker()
    _ = tracker.readings(from: [.init(productID: iso, reply: .level(90, isCharging: false))], now: start)
    #expect(tracker.readings(from: [.init(productID: iso, isConnected: true, reply: nil)], now: start + 60).isEmpty)
}

@Test func stockFirmwareDisconnectsWithoutHolding() {
    var tracker = UltraLinkTracker()
    _ = tracker.readings(from: [.init(productID: iso, reply: .unsupported)], now: start)
    let gone = tracker.readings(from: [.init(productID: iso, isConnected: false, reply: nil)], now: start + 60)
    #expect(gone == [BatteryReading(id: id, name: name, level: nil)])
}
