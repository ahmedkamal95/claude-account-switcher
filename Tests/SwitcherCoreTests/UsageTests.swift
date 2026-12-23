import Foundation
import Testing
@testable import SwitcherCore

func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

@Suite struct UsageTests {
    // Copied from Claude Code 2.1.355.
    let sample = """
    You are currently using your subscription to power your Claude Code usage

    Current session: 3% used · 26m of 5h · resets Dec 23 at 8:10pm (Africa/Cairo)
    Current week (all models): 9% used · day 3 of 7 · resets Dec 28 at 5am (Africa/Cairo)

    What's contributing to your usage?
      65%  Start fresh when you switch tasks · run /clear
    """
    let now = date("2026-12-23T13:36:00Z")

    @Test func readsRealOutput() {
        let u = UsageParser.parse(sample, now: now)
        #expect(u?.fiveHour == UsageWindow(percent: 3, resetsAt: date("2026-12-23T18:10:00Z")))
        #expect(u?.sevenDay == UsageWindow(percent: 9, resetsAt: date("2026-12-28T03:00:00Z")))
    }

    @Test func signedOutOutputIsNotUsage() {
        #expect(UsageParser.parse("Estimated cost:        $0.0000\nTotal duration (API):  0s", now: now) == nil)
        #expect(UsageParser.parse("", now: now) == nil)
    }

    @Test func ignoresPerModelWeek() {
        let u = UsageParser.parse("Current week (Opus): 77% used\nCurrent week (all models): 12% used", now: now)
        #expect(u?.sevenDay?.percent == 12)
        #expect(u?.sevenDay?.resetsAt == nil)
        #expect(u?.fiveHour == nil)
    }

    @Test func yearRollsOver() {
        let d = UsageParser.resetDate(in: "resets Jan 2 at 5am (UTC)", now: date("2026-12-30T00:00:00Z"))
        #expect(d == date("2027-01-02T05:00:00Z"))
    }

    @Test func timeWithoutDateIsTheNextOne() {
        #expect(UsageParser.resetDate(in: "resets 1am (UTC)", now: now) == date("2026-12-24T01:00:00Z"))
        #expect(UsageParser.resetDate(in: "resets 12:30am (UTC)", now: now) == date("2026-12-24T00:30:00Z"))
        #expect(UsageParser.resetDate(in: "resets 12pm (UTC)", now: now) == date("2026-12-24T12:00:00Z"))
    }

    @Test func badResetGivesNoDate() {
        #expect(UsageParser.resetDate(in: "resets soon", now: now) == nil)
        #expect(UsageParser.resetDate(in: "resets Dec 23 at 8pm (Nowhere/Land)", now: now) == nil)
    }

    @Test func expiredWindowIsDropped() {
        let u = UsageParser.parse(sample, now: now)!.droppingExpired(now: date("2026-12-24T00:00:00Z"))
        #expect(u.fiveHour == nil)
        #expect(u.sevenDay?.percent == 9)
    }

    @Test func alertsFireOnceWhenCrossing() {
        func u(_ p: Int) -> Usage { Usage(fiveHour: .init(percent: p, resetsAt: nil), sevenDay: nil, fetchedAt: now) }
        let s = AlertSettings()
        #expect(UsageEvent.between(nil, u(90), settings: s).isEmpty)
        #expect(UsageEvent.between(u(79), u(80), settings: s) == [.reached(80, limit: "5-hour")])
        #expect(UsageEvent.between(u(80), u(85), settings: s).isEmpty)
        #expect(UsageEvent.between(u(50), u(97), settings: s) == [.reached(95, limit: "5-hour")])
        #expect(UsageEvent.between(u(97), u(2), settings: s) == [.reset(limit: "5-hour")])
        #expect(UsageEvent.between(u(40), u(2), settings: s).isEmpty)
        var off = s; off.firstOn = false; off.onReset = false
        #expect(UsageEvent.between(u(79), u(81), settings: off).isEmpty)
        #expect(UsageEvent.between(u(97), u(2), settings: off).isEmpty)
        var own = s; own.first = 50; own.second = 70
        #expect(UsageEvent.between(u(49), u(52), settings: own) == [.reached(50, limit: "5-hour")])
        #expect(UsageEvent.between(u(52), u(71), settings: own) == [.reached(70, limit: "5-hour")])
        own.fiveHour = false
        #expect(UsageEvent.between(u(49), u(99), settings: own).isEmpty)
    }
}

@Suite struct ToolbarTests {
    let now = date("2026-12-23T13:20:00Z")
    let work = Account.standard(id: "w", name: "Work", color: .purple)
    let personal = Account(id: "p", name: "Personal", color: .teal)
    var state: AppState {
        var s = AppState(firstAccount: work); s.accounts.append(personal); s.desktopAccountID = "p"; return s
    }
    var usage: [String: Usage] {
        ["w": Usage(fiveHour: .init(percent: 34, resetsAt: date("2026-12-23T18:10:00Z")),
                    sevenDay: .init(percent: 61, resetsAt: date("2026-12-28T03:00:00Z")), fetchedAt: now),
         "p": Usage(fiveHour: .init(percent: 88, resetsAt: date("2026-12-23T15:00:00Z")),
                    sevenDay: .init(percent: 22, resetsAt: nil), fetchedAt: now)]
    }

    func line(_ change: (inout AppState) -> Void = { _ in }) -> String {
        var s = state; change(&s)
        return ToolbarBuilder.segments(state: s, usage: usage, now: now).map { seg in
            ([seg.name].compactMap { $0 } + seg.limits.map { l in
                [l.label, l.text, l.reset].compactMap { $0 }.joined(separator: " ")
            }).joined(separator: " ")
        }.joined(separator: " | ")
    }

    @Test func standardShowsNameThenBothLimits() { #expect(line() == "Work 5h 34% 7d 61%") }
    @Test func presets() {
        #expect(line { $0.toolbar = ToolbarConfig.Preset.minimal.config } == "34%")
        #expect(line { $0.toolbar = ToolbarConfig.Preset.detailed.config } == "Work 5h 34% 4h 50m 7d 61%")
        #expect(line { $0.toolbar = ToolbarConfig.Preset.both.config } == "Work 5h 34% | Personal 5h 88%")
    }
    @Test func bothShowsOneAccountOnceAndTwoWithTheirSides() {
        for icon in ToolbarConfig.Icon.allCases {
            var s = state; s.toolbar.source = .both; s.toolbar.icon = icon
            let two = ToolbarBuilder.segments(state: s, usage: usage, now: now)
            #expect(two.map(\.surface) == [.cli, .desktop]); #expect(two.map(\.icon) == [.surface, .surface])
            s.desktopAccountID = s.cliAccountID
            let one = ToolbarBuilder.segments(state: s, usage: usage, now: now)
            #expect(one.map(\.name) == ["Work"]); #expect(one[0].icon == (icon == .surface ? .initial : icon))
        }
    }
    @Test func turnsOrangeAtTheFirstAlertLevel() {
        var s = state; s.alerts.first = 60
        #expect(ToolbarBuilder.segments(state: s, usage: usage, now: now)[0].limits.map(\.isWarning) == [false, true])
    }
    @Test func followsEachSurfaceSeparately() {
        #expect(line { $0.toolbar.source = .desktop } == "Personal 5h 88% 7d 22%")
        #expect(line { $0.toolbar.source = .highest } == "Personal 5h 88% 7d 22%")
        #expect(line { $0.cliAccountID = "p" } == "Personal 5h 88% 7d 22%")
    }
    @Test func remainingKeepsTheWarning() {
        var s = state; s.toolbar.source = .desktop; s.toolbar.count = .remaining; s.toolbar.name = .short
        let seg = ToolbarBuilder.segments(state: s, usage: usage, now: now)[0]
        #expect(seg.name == "Pers"); #expect(seg.limits[0].percent == 12); #expect(seg.limits[0].isWarning)
    }
    @Test func missingUsageIsADashNotZero() {
        #expect(ToolbarBuilder.segments(state: state, usage: [:], now: now)[0].limits[0].text == "–")
    }
    @Test func customConfigHasNoPresetAndSurvivesSaving() throws {
        var c = ToolbarConfig(); #expect(c.preset == .standard)
        c.look = .mono; #expect(c.preset == nil)
        #expect(try JSONDecoder().decode(ToolbarConfig.self, from: JSONEncoder().encode(c)) == c)
    }
    @Test func timeLeft() {
        #expect(ResetText.timeLeft(now.addingTimeInterval(100 * 60), now: now) == "1h 40m")
        #expect(ResetText.timeLeft(now.addingTimeInterval(86400 * 2), now: now) == "2d")
        #expect(ResetText.timeLeft(now.addingTimeInterval(-5), now: now) == "0m")
    }
    @Test func anyAccountCanBeRemovedEvenTheLast() {
        var s = state; s.remove("w")
        #expect(s.accounts.map(\.id) == ["p"]); #expect(s.cliAccountID == "p"); #expect(s.desktopAccountID == "p")
        s.remove("p")
        #expect(s.accounts.isEmpty); #expect(ToolbarBuilder.segments(state: s, usage: usage).isEmpty)
        s.add(work); #expect(s.cliAccountID == "w"); #expect(s.desktopAccountID == "w")
    }
}
