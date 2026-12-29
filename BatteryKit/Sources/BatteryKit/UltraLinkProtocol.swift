import Foundation

/// Raw HID protocol (usage page 0xFF60) of the Keychron Ultra-Link 8K receiver.
/// `B2` lists the paired devices; `A7 31` is forwarded to the keyboard, which answers
/// with its battery level if its firmware knows the command (Keychron/zmk#15).
public enum UltraLinkProtocol {
    public static let vendorID = 0x3434
    public static let receiverProductID = 0xD028
    public static let usagePage = 0xFF60
    public static let usage = 0x61
    public static let reportLength = 32

    public static let slotsRequest = request(0xB2)
    public static let batteryRequest = request(0xA7, 0x31)

    public struct Slot: Equatable, Sendable {
        public let productID: Int
        public let isConnected: Bool
    }

    public enum BatteryReply: Equatable, Sendable {
        case level(Int, isCharging: Bool)
        /// Stock firmware echoes the request with an empty payload.
        case unsupported
    }

    /// Only keyboards known to speak this protocol are ever queried.
    public static func keyboardName(productID: Int) -> String? {
        switch productID {
        case 0x1260, 0x1261, 0x1262: "Keychron Q6 Ultra 8K" // ANSI, ISO, JIS
        default: nil
        }
    }

    /// The occupied slots, or nil if this is not a slot list.
    public static func slots(from report: [UInt8]) -> [Slot]? {
        guard report.count >= 17, report[0] == 0xB2 else { return nil }
        return [2, 7, 12].compactMap { offset in
            guard word(report, offset) == vendorID else { return nil }
            return Slot(productID: word(report, offset + 2), isConnected: report[offset + 4] == 1)
        }
    }

    /// The battery reply, or nil if this report answers something else or makes no sense.
    /// Replies to other apps, such as Keychron Launcher, arrive here too.
    public static func battery(from report: [UInt8]) -> BatteryReply? {
        guard report.count >= 4, report[0] == 0xA7, report[1] == 0x31 else { return nil }
        switch (report[2], report[3]) {
        case (0, 0): return .unsupported
        case (1...100, 0...1): return .level(Int(report[2]), isCharging: report[3] == 1)
        default: return nil
        }
    }

    private static func request(_ bytes: UInt8...) -> [UInt8] {
        bytes + [UInt8](repeating: 0, count: reportLength - bytes.count)
    }

    private static func word(_ report: [UInt8], _ offset: Int) -> Int {
        Int(report[offset]) | Int(report[offset + 1]) << 8
    }
}

/// Outcome of asking the receiver once. `reply` is nil when the keyboard is asleep,
/// switched off, on another connection, did not answer, or was not due to be asked.
public struct UltraLinkPoll: Equatable, Sendable {
    public let productID: Int
    public let isConnected: Bool
    public let reply: UltraLinkProtocol.BatteryReply?

    public init(productID: Int, isConnected: Bool = true, reply: UltraLinkProtocol.BatteryReply?) {
        self.productID = productID
        self.isConnected = isConnected
        self.reply = reply
    }
}

/// Decides when to ask a keyboard for its battery. Listing the slots only involves the
/// receiver, but a battery query makes the keyboard's radio more active for a few seconds.
public struct UltraLinkSchedule: Sendable {
    /// Slightly under 5 minutes, so a timer firing a moment early still counts.
    public static let interval: TimeInterval = 5 * 60 - 5

    private var lastReply: [Int: Date] = [:]

    public init() {}

    /// True for a keyboard that just connected, has not answered yet, or answered long enough ago.
    public mutating func shouldAsk(_ slot: UltraLinkProtocol.Slot, now: Date, isManual: Bool) -> Bool {
        guard slot.isConnected else {
            lastReply[slot.productID] = nil
            return false
        }
        guard !isManual, let last = lastReply[slot.productID] else { return true }
        return now.timeIntervalSince(last) >= Self.interval
    }

    public mutating func replied(productID: Int, now: Date) {
        lastReply[productID] = now
    }
}

/// Turns polls into readings. A sleeping keyboard drops off the receiver, so its
/// last level is held for a while instead of showing it as disconnected. A held
/// level gives way to any current one, such as Bluetooth after switching over.
public struct UltraLinkTracker {
    public static let gracePeriod: TimeInterval = 30 * 60

    private var lastAnswer: [Int: (date: Date, reading: BatteryReading)] = [:]

    public init() {}

    /// Pass nil when no receiver is plugged in, an empty list when it has no known keyboard.
    public mutating func readings(from polls: [UltraLinkPoll]?, now: Date) -> [BatteryReading] {
        var result: [BatteryReading] = []

        for poll in polls ?? [] {
            guard let name = UltraLinkProtocol.keyboardName(productID: poll.productID) else { continue }
            let id = "ultralink-\(poll.productID)"

            if !poll.isConnected {
                guard let last = lastAnswer[poll.productID], !last.reading.isHeld else { continue }
                if let level = last.reading.level {
                    let held = BatteryReading(id: id, name: name, level: level, isHeld: true)
                    lastAnswer[poll.productID] = (last.date, held)
                    result.append(held)
                } else {
                    lastAnswer[poll.productID] = nil
                    result.append(BatteryReading(id: id, name: name, level: nil))
                }
                continue
            }

            let reading: BatteryReading
            switch poll.reply {
            case .level(let level, let isCharging):
                reading = BatteryReading(id: id, name: name, level: level, isCharging: isCharging)
            case .unsupported:
                // Firmware that has reported a level before does support it; this is a hiccup
                if lastAnswer[poll.productID]?.reading.level != nil { continue }
                reading = BatteryReading(id: id, name: name, level: nil, lacksBatteryReport: true)
            case nil:
                continue
            }
            lastAnswer[poll.productID] = (now, reading)
            result.append(reading)
        }

        for (productID, last) in lastAnswer where polls == nil || now.timeIntervalSince(last.date) >= Self.gracePeriod {
            lastAnswer[productID] = nil
            result.append(BatteryReading(id: last.reading.id, name: last.reading.name, level: nil))
        }
        return result
    }
}
