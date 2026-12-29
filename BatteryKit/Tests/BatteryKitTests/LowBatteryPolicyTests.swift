import Testing
@testable import BatteryKit

private func alerts(_ levels: [Int], policy: LowBatteryPolicy = LowBatteryPolicy()) -> [Int] {
    var policy = policy
    return levels.filter { policy.shouldAlert(for: Device(id: "a", name: "Q6", level: $0)) }
}

@Test func alertsOnceAtEachThreshold() {
    #expect(alerts([30, 21, 20, 19, 21, 18, 11, 10, 9, 1]) == [20, 10])
}

@Test func firstReadingBelowBothThresholdsAlertsOnce() {
    #expect(alerts([7, 6, 12, 15]) == [7])
}

@Test func alertsAgainOnlyAfterCharging() {
    #expect(alerts([20, 24, 20]) == [20])
    #expect(alerts([20, 25, 20]) == [20, 20])
}

@Test func remembersAlertsAcrossLaunches() {
    #expect(alerts([18, 10], policy: LowBatteryPolicy(alerted: ["Q6": 20])) == [10])
}

@Test func chargingHeldAndUnknownLevelsNeverAlert() {
    var policy = LowBatteryPolicy()
    let quiet = [
        Device(id: "a", name: "Q6", level: 5, isCharging: true),
        Device(id: "a", name: "Q6", level: 5, isHeld: true),
        Device(id: "a", name: "Q6", level: nil)
    ].filter { policy.shouldAlert(for: $0) }
    #expect(quiet.isEmpty)
    #expect(policy == LowBatteryPolicy())
}

@Test func sameDeviceOverTwoConnectionsAlertsOnce() {
    var policy = LowBatteryPolicy()
    let receiver = policy.shouldAlert(for: Device(id: "ultralink-1", name: "Q6", level: 20))
    let bluetooth = policy.shouldAlert(for: Device(id: "ble", name: "Q6", level: 20))
    let mouse = policy.shouldAlert(for: Device(id: "m", name: "MX Master 4", level: 20))
    #expect([receiver, bluetooth, mouse] == [true, false, true])
}
