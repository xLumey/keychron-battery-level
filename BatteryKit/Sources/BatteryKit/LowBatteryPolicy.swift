/// Decides when a low battery is worth an alert: once at 20% and once at 10% per
/// discharge. Keyed by name, so a device seen over Bluetooth and a receiver counts once.
public struct LowBatteryPolicy: Equatable, Sendable {
    public static let thresholds = [10, 20]
    /// Alerts are possible again from this level on, so a level hovering around 20% alerts once.
    public static let rearmLevel = 25

    /// The lowest threshold already alerted, by device name. Persisted by the app.
    public private(set) var alerted: [String: Int]

    public init(alerted: [String: Int] = [:]) {
        self.alerted = alerted
    }

    /// True if the device just reached a threshold it has not alerted for.
    public mutating func shouldAlert(for device: Device) -> Bool {
        // Charging pushes the reported level up, and a held level is not a current one
        guard let level = device.level, !device.isCharging, !device.isHeld else { return false }

        if level >= Self.rearmLevel {
            alerted[device.name] = nil
            return false
        }
        guard let threshold = Self.thresholds.first(where: { level <= $0 }),
              threshold < alerted[device.name] ?? .max else { return false }
        alerted[device.name] = threshold
        return true
    }
}
