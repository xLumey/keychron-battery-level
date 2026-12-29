public struct Device: Equatable, Sendable {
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

/// Latest reading per source id, collapsed to one device per name.
public struct DeviceStore {
    private struct Entry {
        var device: Device
        var sequence: Int
        /// When this source last connected (got a level or a cable); nil while disconnected
        var connectedSince: Int?
    }

    private var entries: [String: Entry] = [:]
    private var sequence = 0

    public init() {}

    /// An empty name keeps the stored one. A reading with neither a valid level nor
    /// a cable or 2.4 GHz link, for an id the store has never seen, is ignored, so sources that
    /// never reported a battery leave no "Disconnected" rows behind.
    public mutating func apply(_ reading: BatteryReading) {
        let existing = entries[reading.id]
        let level = reading.level.flatMap { (0...100).contains($0) ? $0 : nil }
        guard existing != nil || level != nil || reading.isWired || reading.lacksBatteryReport,
              let name = reading.name.isEmpty ? existing?.device.name : reading.name else { return }

        sequence += 1
        let isConnected = !reading.isHeld && (level != nil || reading.isWired || reading.lacksBatteryReport)
        let connectedSince = isConnected ? (existing?.connectedSince ?? sequence) : nil
        entries[reading.id] = Entry(
            device: Device(
                id: reading.id,
                name: name,
                level: level,
                isWired: reading.isWired,
                isCharging: reading.isCharging,
                lacksBatteryReport: reading.lacksBatteryReport,
                isHeld: reading.isHeld
            ),
            sequence: sequence,
            connectedSince: connectedSince
        )
    }

    /// One device per name, sorted by name. A connected source with a battery level
    /// beats a wired one; otherwise the source that connected first keeps the slot
    /// while it stays connected. Without a connected source, a held level is shown,
    /// and otherwise the latest reading.
    public var visibleDevices: [Device] {
        Dictionary(grouping: entries.values, by: \.device.name)
            .values
            .compactMap { group in
                let connected = group.compactMap { entry in entry.connectedSince.map { (since: $0, device: entry.device) } }
                let withLevel = connected.filter { $0.device.level != nil }
                if let first = (withLevel.isEmpty ? connected : withLevel).min(by: { $0.since < $1.since }) {
                    return first.device
                }
                let held = group.filter { $0.device.isHeld && $0.device.level != nil }
                return (held.isEmpty ? group : held).max { $0.sequence < $1.sequence }?.device
            }
            .sorted { $0.name < $1.name }
    }
}

extension Device {
    /// "57%", or "~96% ⚡" while charging: the keyboard derives the level from the
    /// battery voltage, which charging pushes up.
    public var levelText: String? {
        level.map { isCharging ? "~\($0)% ⚡" : "\($0)%" }
    }
}
