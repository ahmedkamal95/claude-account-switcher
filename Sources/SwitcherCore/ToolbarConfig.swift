import Foundation

public struct ToolbarConfig: Codable, Equatable, Sendable {
    public enum Source: String, Codable, CaseIterable, Sendable { case cli, desktop, both, highest }
    public enum Name: String, Codable, CaseIterable, Sendable { case full, short, hidden }
    public enum Icon: String, Codable, CaseIterable, Sendable { case initial, surface, hidden }
    public enum Display: String, Codable, CaseIterable, Sendable { case number, bar, ring, barAndNumber }
    public enum Count: String, Codable, CaseIterable, Sendable { case used, remaining }
    public enum Reset: String, Codable, CaseIterable, Sendable { case hidden, fiveHour, sevenDay, both }
    public enum ResetFormat: String, Codable, CaseIterable, Sendable { case timeLeft, clock }
    public enum Look: String, Codable, CaseIterable, Sendable { case account, warnings, mono }

    public var source = Source.cli
    public var name = Name.full
    public var icon = Icon.initial
    public var showFiveHour = true
    public var showSevenDay = true
    public var showLabels = true
    public var display = Display.number
    public var count = Count.used
    public var reset = Reset.hidden
    public var resetFormat = ResetFormat.timeLeft
    public var look = Look.account

    public init() {}

    public enum Preset: String, CaseIterable, Sendable {
        case minimal, standard, detailed, both

        public var config: ToolbarConfig {
            var c = ToolbarConfig()
            switch self {
            case .standard: break
            case .minimal: c.name = .hidden; c.showSevenDay = false; c.showLabels = false
            case .detailed: c.display = .barAndNumber; c.reset = .fiveHour
            case .both: c.source = .both; c.icon = .surface; c.showSevenDay = false
            }
            return c
        }
    }

    public var preset: Preset? { Preset.allCases.first { $0.config == self } }

    /// With everything hidden there would be nothing left to click, so the app icon is shown instead.
    public var isEmpty: Bool { name == .hidden && icon == .hidden && !showFiveHour && !showSevenDay }
}

/// One limit as it should appear in the toolbar.
public struct ToolbarLimit: Equatable, Sendable {
    public var label: String?
    public var percent: Int?
    public var isWarning: Bool
    public var reset: String?
    public var text: String { percent.map { "\($0)%" } ?? "–" }
}

public struct ToolbarSegment: Equatable, Sendable {
    public var surface: Surface
    public var icon: ToolbarConfig.Icon
    public var account: Account
    public var name: String?
    public var limits: [ToolbarLimit]
}

public enum ToolbarBuilder {
    public static func segments(state: AppState, usage: [String: Usage], now: Date = Date(),
                                calendar: Calendar = .current) -> [ToolbarSegment] {
        let c = state.toolbar
        let targets: [(Surface, String)]
        var icon = c.icon
        switch c.source {
        case .cli: targets = [(.cli, state.cliAccountID)]
        case .desktop: targets = [(.desktop, state.desktopAccountID)]
        case .both where state.cliAccountID == state.desktopAccountID:
            // One account on both sides is shown once, so an icon for one side would be wrong.
            targets = [(.cli, state.cliAccountID)]
            if icon == .surface { icon = .initial }
        case .both:
            targets = [(.cli, state.cliAccountID), (.desktop, state.desktopAccountID)]
            icon = .surface
        case .highest:
            let top = state.accounts.max { peak(usage[$0.id]) < peak(usage[$1.id]) }
            let id = top.map(\.id) ?? state.cliAccountID
            targets = [(id == state.desktopAccountID && id != state.cliAccountID ? .desktop : .cli, id)]
        }
        return targets.compactMap { surface, id in
            guard let account = state.account(id) else { return nil }
            let u = usage[id]
            var limits: [ToolbarLimit] = []
            if c.showFiveHour {
                limits.append(limit(u?.fiveHour, "5h", c, state.alerts.first, c.reset == .fiveHour || c.reset == .both, now, calendar))
            }
            if c.showSevenDay {
                limits.append(limit(u?.sevenDay, "7d", c, state.alerts.first, c.reset == .sevenDay || c.reset == .both, now, calendar))
            }
            let name: String? = switch c.name {
            case .full: account.name
            case .short: String(account.name.prefix(4))
            case .hidden: nil
            }
            return ToolbarSegment(surface: surface, icon: icon, account: account, name: name, limits: limits)
        }
    }

    private static func peak(_ u: Usage?) -> Int { max(u?.fiveHour?.percent ?? -1, u?.sevenDay?.percent ?? -1) }

    private static func limit(_ w: UsageWindow?, _ label: String, _ c: ToolbarConfig, _ warnAt: Int, _ showReset: Bool,
                              _ now: Date, _ calendar: Calendar) -> ToolbarLimit {
        let used = w?.percent
        return ToolbarLimit(
            label: c.showLabels ? label : nil,
            percent: used.map { c.count == .used ? $0 : max(0, 100 - $0) },
            isWarning: (used ?? 0) >= warnAt,
            reset: showReset ? w?.resetsAt.map {
                c.resetFormat == .timeLeft ? ResetText.timeLeft($0, now: now) : ResetText.clock($0, now: now, calendar: calendar)
            } : nil)
    }
}

public enum ResetText {
    public static func timeLeft(_ date: Date, now: Date = Date()) -> String {
        let minutes = max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        let (d, h, m) = (minutes / 1440, minutes % 1440 / 60, minutes % 60)
        if d > 0 { return h > 0 ? "\(d)d \(h)h" : "\(d)d" }
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return "\(m)m"
    }

    /// A time for today, otherwise a short weekday.
    public static func clock(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone)
        style = calendar.isDate(date, inSameDayAs: now) || date.timeIntervalSince(now) < 12 * 3600
            ? style.hour().minute() : style.weekday(.abbreviated)
        return date.formatted(style)
    }
}
