import Foundation
import XCTest
@testable import BackgroundLock

final class EyeEngineTests: XCTestCase {
    private let midnight = Date(timeIntervalSince1970: 1_728_000_000)
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }
    private var rules: EyeRules {
        var value = EyeRules()
        value.enabled = true
        return value
    }

    @discardableResult
    private func advance(_ engine: inout EyeEngine, _ settings: EyeRules, _ seconds: Int,
                         active: Bool = true, away: Bool = false, available: Bool = true) -> [EyeEngine.Event] {
        var remaining = seconds
        var result = [EyeEngine.Event]()
        while remaining > 0 {
            let slice = min(remaining, 60)
            let time = engine.clock.date.addingTimeInterval(Double(slice))
            result += engine.advance(to: time, active: active, away: away, available: available, rules: settings)
            remaining -= slice
        }
        return result
    }

    func testMinuteSamplingAndVideoOptIn() {
        var settings = rules
        let signals = EyeSignals(pointerAge: 61, keyboardAge: 22, visualChange: true)
        XCTAssertTrue(signals.used(within: 60, rules: settings))
        settings.keyboard = false
        XCTAssertFalse(signals.used(within: 60, rules: settings))
        settings.screenChanges = true
        XCTAssertTrue(signals.used(within: 60, rules: settings))
        settings.mode = .continuous
        XCTAssertTrue(EyeSignals(pointerAge: .infinity, keyboardAge: .infinity, visualChange: false)
            .used(within: 60, rules: settings))
        XCTAssertFalse(VisualActivity.differs([0, 0], [1, 2]))
        XCTAssertTrue(VisualActivity.differs([0, 0], [0, 255]))
    }

    func testProportionalWorkAndRest() {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        var settings = rules
        settings.workMinutes = 100
        advance(&engine, settings, 35 * 60)
        XCTAssertEqual(engine.percent, 35)
        advance(&engine, settings, 60, active: false)
        XCTAssertEqual(engine.percent, 15)
        advance(&engine, settings, 240, active: false)
        XCTAssertEqual(engine.percent, 0)
        XCTAssertEqual(engine.day.usage, 2100)
        XCTAssertEqual(engine.day.reminders, 0)
    }

    func testBaselineAndManualCompletion() {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        XCTAssertEqual(advance(&engine, rules, 3600), [.advance, .reminder])
        XCTAssertEqual(engine.percent, 100)
        XCTAssertEqual(engine.day.peak, 0)
        XCTAssertEqual(engine.currentBreak?.remaining(engine.clock.date), 300)
        XCTAssertEqual(advance(&engine, rules, 300), [.finished])
        XCTAssertEqual(engine.percent, 0)
        XCTAssertEqual(engine.day.completionRate, 100)
        XCTAssertEqual(engine.day.usage, 3600)
        engine.start(rules, manual: true)
        engine.start(rules, manual: true)
        XCTAssertEqual(engine.day.popups, 2)
        XCTAssertEqual(advance(&engine, rules, 300), [.finished])
        XCTAssertEqual(engine.day.completed, 2)
    }

    func testNotificationsAndPeakRepeatDoNotInflateCompliance() {
        var settings = rules
        settings.style = .notification
        var engine = EyeEngine(now: midnight, calendar: calendar)
        XCTAssertEqual(advance(&engine, settings, 3600), [.reminder])
        XCTAssertNil(engine.currentBreak)
        XCTAssertTrue(advance(&engine, settings, 299).isEmpty)
        XCTAssertEqual(advance(&engine, settings, 1), [.reminder])
        XCTAssertEqual(engine.day.peak, 300)
        XCTAssertNil(engine.day.completionRate)
        engine.start(settings, manual: true)
        XCTAssertEqual(engine.currentBreak?.style, .mini)
    }

    func testPauseStillCountsAndDailyAlertsFireOnce() {
        var settings = rules
        settings.style = .notification
        settings.daily = true
        settings.firstHours = 1
        settings.secondHours = 2
        var engine = EyeEngine(now: midnight, calendar: calendar)
        engine.pause(until: midnight.addingTimeInterval(3660))
        XCTAssertEqual(advance(&engine, settings, 3600), [])
        XCTAssertEqual(engine.day.usage, 3600)
        XCTAssertEqual(advance(&engine, settings, 60), [.daily(1), .reminder])
        let later = advance(&engine, settings, 3700)
        XCTAssertFalse(later.contains(.daily(1)))
        XCTAssertEqual(later.filter { $0 == .daily(2) }.count, 1)
    }

    func testSkipIsNotACompletionAndChallengeCannotBeBypassed() throws {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        var settings = rules
        settings.skip = .challenge
        advance(&engine, settings, 3600)
        let answer = try XCTUnwrap(engine.currentBreak?.challenge) + 17
        engine.skip(settings)
        engine.skip(settings, answer: answer + 1)
        XCTAssertNotNil(engine.currentBreak)
        engine.skip(settings, answer: answer)
        XCTAssertNil(engine.currentBreak)
        XCTAssertEqual(engine.day.skipped, 1)
        XCTAssertEqual(engine.day.completionRate, 0)
        XCTAssertTrue(advance(&engine, settings, 240).isEmpty)
        XCTAssertEqual(advance(&engine, settings, 60), [.reminder])
        settings.skip = .hidden
        engine.skip(settings, answer: answer)
        XCTAssertNotNil(engine.currentBreak)
        advance(&engine, settings, 300)
        XCTAssertEqual(engine.day.completionRate, 50)
    }

    func testAwayOverridesActivityAndNeverAutoCompletesCancelledCountdown() {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        var settings = rules
        settings.mode = .continuous
        advance(&engine, settings, 3600)
        XCTAssertTrue(advance(&engine, settings, 601, active: true, away: true).isEmpty)
        XCTAssertEqual(engine.percent, 0)
        XCTAssertEqual(engine.day.usage, 3600)
        XCTAssertEqual(engine.day.completed, 0)
        XCTAssertNil(engine.currentBreak)
        XCTAssertTrue(advance(&engine, settings, 60).isEmpty)
    }

    @MainActor func testCoverOutlivesDisplaySleepAndCancelsBreak() async {
        var settings = rules
        settings.mode = .continuous
        var engine = EyeEngine(now: midnight, calendar: calendar)
        advance(&engine, settings, 3600)
        var date = engine.clock.date
        let monitor = EyeMonitor(engine: engine, readDate: { date })
        monitor.rules = settings
        monitor.setAway(.cover, true)
        XCTAssertNil(monitor.engine.currentBreak)
        date.addTimeInterval(60)
        monitor.setAway(.display, true)
        date.addTimeInterval(60)
        monitor.setAway(.display, false)
        XCTAssertEqual(monitor.engine.percent, 60)
        date.addTimeInterval(180)
        monitor.setAway(.cover, false)
        XCTAssertEqual(monitor.engine.percent, 0)
        XCTAssertEqual(monitor.engine.day.usage, 3600)
        XCTAssertEqual(monitor.engine.day.skipped, 1)
        XCTAssertEqual(monitor.engine.day.completed, 0)
    }

    func testNoBurstDuringModalAndLongSleep() {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        XCTAssertTrue(advance(&engine, rules, 3660, available: false).isEmpty)
        XCTAssertEqual(advance(&engine, rules, 60), [.reminder])
        engine.interrupt()
        let wake = engine.clock.date.addingTimeInterval(7200)
        XCTAssertEqual(engine.advance(to: wake, active: true, away: false, available: true, rules: rules), [])
        XCTAssertEqual(engine.percent, 0)
        XCTAssertEqual(engine.day.usage, 3720)
        XCTAssertEqual(engine.day.peak, 120)
    }

    func testMidnightBreakAndDaySplitting() {
        var engine = EyeEngine(now: midnight.addingTimeInterval(-90), calendar: calendar)
        advance(&engine, rules, 60)
        engine.start(rules, manual: true)
        advance(&engine, rules, 300)
        XCTAssertEqual(engine.archived.count, 1)
        XCTAssertEqual(engine.archived.first?.usage, 60)
        XCTAssertEqual(engine.archived.first?.completed, 1)
        XCTAssertEqual(engine.day.completed, 0)
        XCTAssertEqual(engine.day.usage, 0)
        XCTAssertEqual(engine.day.start, midnight)
        var across = EyeEngine(now: midnight.addingTimeInterval(-20), calendar: calendar)
        advance(&across, rules, 60)
        XCTAssertEqual(across.day.usage, 40)
        XCTAssertEqual(across.archived.first?.usage, 20)
    }

    func testSkipAndCompletionHaveSameCalendarAttribution() {
        var engine = EyeEngine(now: midnight.addingTimeInterval(-30), calendar: calendar)
        engine.start(rules, manual: true)
        advance(&engine, rules, 60)
        engine.skip(rules)
        XCTAssertEqual(engine.archived.first?.popups, 1)
        XCTAssertEqual(engine.archived.first?.skipped, 1)
        XCTAssertEqual(engine.day.skipped, 0)
    }

    func testShortBreakAndDisabledMaster() {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        var settings = rules
        settings.workMinutes = 20
        settings.restSeconds = 20
        XCTAssertEqual(advance(&engine, settings, 1200), [.advance, .reminder])
        XCTAssertEqual(engine.currentBreak?.remaining(engine.clock.date), 20)
        advance(&engine, settings, 19)
        XCTAssertEqual(engine.currentBreak?.remaining(engine.clock.date), 1)
        XCTAssertEqual(advance(&engine, settings, 1), [.finished])
        settings.enabled = false
        engine.start(settings, manual: true)
        XCTAssertTrue(advance(&engine, settings, 1200).isEmpty)
        XCTAssertEqual(engine.day.usage, 1200)
        XCTAssertNil(engine.currentBreak)
    }

    func testCheckpointRestoresAndDoesNotReplayBreak() throws {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        let settings = try JSONDecoder().decode(EyeRules.self, from: JSONEncoder().encode(rules))
        advance(&engine, settings, 1800)
        engine.pause(until: midnight.addingTimeInterval(3600))
        var restored = EyeEngine(now: midnight.addingTimeInterval(1860), day: engine.day, calendar: calendar)
        restored.restore(engine.clock, rules: settings)
        XCTAssertEqual(restored.percent, 30)
        XCTAssertEqual(restored.clock.pauseUntil, engine.clock.pauseUntil)
        XCTAssertNil(restored.currentBreak)
    }

    func testMinuteCSVAndWeightedHistory() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let history = EyeHistory(directory: base)
        var engine = EyeEngine(now: midnight, calendar: calendar)
        var settings = rules
        settings.style = .notification
        advance(&engine, settings, 3660)
        var first = engine.day
        first.popups = 1
        first.completed = 1
        var next = EyeDay(start: midnight.addingTimeInterval(86400))
        next.reminders = 3
        next.popups = 3
        next.completed = 1
        try history.save(first)
        try history.save(next)
        let summary = try history.summaries()
        XCTAssertEqual(summary.count, 2)
        XCTAssertEqual(summary.first?.usage, 3660)
        XCTAssertEqual(summary.first?.peak, 60)
        XCTAssertEqual(EyeSummary.groups(summary, component: .month, calendar: calendar).first?.rate, 50)
        let csv = base.appendingPathComponent("test.csv")
        try history.export(to: csv)
        let rows = try String(contentsOf: csv, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(rows.count, 62)
        XCTAssertTrue(rows.last?.hasSuffix(",100,1,60,60") == true)
    }
}
