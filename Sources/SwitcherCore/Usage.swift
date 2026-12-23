import Foundation

public struct UsageWindow: Codable, Equatable, Sendable {
    public var percent: Int
    public var resetsAt: Date?
    public init(percent: Int, resetsAt: Date?) { self.percent = percent; self.resetsAt = resetsAt }
}

public struct Usage: Codable, Equatable, Sendable {
    public var fiveHour: UsageWindow?
    public var sevenDay: UsageWindow?
    public var fetchedAt: Date
    public init(fiveHour: UsageWindow?, sevenDay: UsageWindow?, fetchedAt: Date) {
        self.fiveHour = fiveHour; self.sevenDay = sevenDay; self.fetchedAt = fetchedAt
    }

    /// Clears a window whose reset time has passed: its old percentage no longer means anything.
    public func droppingExpired(now: Date) -> Usage {
        func keep(_ w: UsageWindow?) -> UsageWindow? {
            guard let w, let r = w.resetsAt, r <= now else { return w }
            return nil
        }
        return Usage(fiveHour: keep(fiveHour), sevenDay: keep(sevenDay), fetchedAt: fetchedAt)
    }
}

/// Reads the text of `claude -p "/usage"`. Returns nil rather than guessing when it does not recognise it.
public enum UsageParser {
    public static func parse(_ text: String, now: Date = Date()) -> Usage? {
        var five: UsageWindow?, seven: UsageWindow?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let lower = line.lowercased()
            if five == nil, lower.hasPrefix("current session") { five = window(line, now) }
            // Per-model weeks look like "Current week (Opus)"; only the overall one is wanted.
            if seven == nil, lower.hasPrefix("current week (all models)") || lower.hasPrefix("current week:") {
                seven = window(line, now)
            }
        }
        guard five != nil || seven != nil else { return nil }
        return Usage(fiveHour: five, sevenDay: seven, fetchedAt: now)
    }

    private static func window(_ line: String, _ now: Date) -> UsageWindow? {
        guard let m = line.firstMatch(of: /(\d+)(?:\.\d+)?% used/), let p = Int(m.1) else { return nil }
        return UsageWindow(percent: p, resetsAt: resetDate(in: line, now: now))
    }

    static func resetDate(in line: String, now: Date) -> Date? {
        let pattern = /resets (?:([A-Za-z]{3}) (\d{1,2})(?:,? at|,) )?(\d{1,2})(?::(\d{2}))?\s?([AaPp][Mm])(?: \(([^)]+)\))?/
        guard let m = line.firstMatch(of: pattern), let hour12 = Int(m.3), (1...12).contains(hour12) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        if let zone = m.6 {
            guard let tz = TimeZone(identifier: String(zone)) else { return nil }
            cal.timeZone = tz
        }
        var parts = DateComponents()
        parts.hour = hour12 % 12 + (m.5.lowercased() == "pm" ? 12 : 0)
        parts.minute = m.4.flatMap { Int($0) } ?? 0
        if let mon = m.1, let day = m.2 {
            let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
            guard let i = months.firstIndex(of: mon.lowercased()) else { return nil }
            parts.month = i + 1
            parts.day = Int(day)
            // No year is printed. Choose the one that lands nearest, so 31 Dec to 1 Jan works.
            let year = cal.component(.year, from: now)
            return [year - 1, year, year + 1].compactMap { y -> Date? in
                parts.year = y
                return cal.date(from: parts)
            }.min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
        }
        return cal.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
    }
}

public enum UsageEvent: Equatable, Sendable {
    case reached(Int, limit: String)
    case reset(limit: String)

    /// What changed between two readings that is worth a notification.
    public static func between(_ old: Usage?, _ new: Usage, settings: AlertSettings) -> [UsageEvent] {
        guard let old else { return [] }
        return (settings.fiveHour ? check(old.fiveHour, new.fiveHour, "5-hour", settings) : [])
            + (settings.sevenDay ? check(old.sevenDay, new.sevenDay, "7-day", settings) : [])
    }

    private static func check(_ old: UsageWindow?, _ new: UsageWindow?, _ limit: String,
                              _ s: AlertSettings) -> [UsageEvent] {
        guard let old, let new else { return [] }
        if new.percent < old.percent {
            return s.onReset && old.percent >= s.first && new.percent < s.first ? [.reset(limit: limit)] : []
        }
        if s.secondOn, old.percent < s.second, new.percent >= s.second { return [.reached(s.second, limit: limit)] }
        if s.firstOn, old.percent < s.first, new.percent >= s.first { return [.reached(s.first, limit: limit)] }
        return []
    }
}
