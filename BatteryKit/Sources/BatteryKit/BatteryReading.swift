import Foundation

extension Notification.Name {
    /// Posted on the main queue with a `BatteryReading` as the object.
    public static let didUpdateBatteryReading = Notification.Name("didUpdateBatteryReading")
}

/// One battery report from any source. A `nil` level means disconnected or unknown.
/// `isWired` marks a device on a USB cable, which reports no battery level.
public struct BatteryReading: Equatable, Sendable {
    public let id: String
    public let name: String
    public let level: Int?
    public let isWired: Bool
    public let isCharging: Bool
    /// Connected over 2.4 GHz, but the keyboard's firmware doesn't report its battery.
    public let lacksBatteryReport: Bool
    /// The last known level of a device that is asleep or gone, not a current one.
    public let isHeld: Bool

    public init(id: String, name: String, level: Int?, isWired: Bool = false, isCharging: Bool = false, lacksBatteryReport: Bool = false, isHeld: Bool = false) {
        self.id = id
        self.name = name
        self.level = level
        self.isWired = isWired
        self.isCharging = isCharging
        self.lacksBatteryReport = lacksBatteryReport
        self.isHeld = isHeld
    }
}

public enum BatteryTier: Equatable, Sendable {
    case critical, low, normal

    public init(level: Int) {
        switch level {
        case ...10: self = .critical
        case 11...30: self = .low
        default: self = .normal
        }
    }
}
