import Foundation
import XCTest
@testable import BackgroundLock

final class MoonveilTests: XCTestCase {
    private let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(3600 * 10)
    private var rules: EyeRules {
        var value = EyeRules()
        value.enabled = true
        value.workMinutes = 1
        value.restSeconds = 20
        return value
    }

    @discardableResult
    private func advance(_ engine: inout EyeEngine, by seconds: Int, active: Bool = true,
                         away: Bool = false) -> [EyeEngine.Event] {
        var results: [EyeEngine.Event] = []
        var left = seconds
        while left > 0 {
            let amount = min(5, left)
            results += engine.advance(to: engine.clock.date.addingTimeInterval(Double(amount)),
                                      active: active, away: away, available: true, rules: rules)
            left -= amount
        }
        return results
    }

    func testSnoozeStartsOneReplacementBreakAndDoesNotLowerCompletion() {
        var engine = EyeEngine(now: start)
        XCTAssertEqual(advance(&engine, by: 60), [.reminder])
        advance(&engine, by: 4)
        engine.snooze(rules)
        XCTAssertNil(engine.currentBreak)
        XCTAssertEqual(engine.day.deferred, 1)
        XCTAssertEqual(engine.day.skipped, 0)
        XCTAssertNil(engine.day.completionRate)
        XCTAssertEqual(engine.nextReminder(rules), start.addingTimeInterval(364))
        XCTAssertEqual(advance(&engine, by: 299), [])
        XCTAssertEqual(advance(&engine, by: 1), [.reminder])
        XCTAssertEqual(advance(&engine, by: 20), [.finished])
        XCTAssertEqual(engine.day.completed, 1)
        XCTAssertEqual(engine.day.countedBreaks, 1)
        XCTAssertEqual(EyeSummary(engine.day).rate, 100)
    }

    func testFullRecoveryCancelsSnoozeEvenWithAutomationBehindCover() {
        var engine = EyeEngine(now: start)
        advance(&engine, by: 60)
        engine.snooze(rules)
        XCTAssertEqual(advance(&engine, by: 310, away: true), [])
        XCTAssertEqual(engine.day.usage, 60)
        XCTAssertEqual(engine.percent, 0)
        XCTAssertNil(engine.clock.snoozedUntil)
        XCTAssertEqual(engine.nextReminder(rules), start.addingTimeInterval(430))
    }

    func testSnoozeCannotBypassChallengeOrHiddenSkip() {
        for choice in [EyeRules.Skip.challenge, .hidden] {
            var settings = rules
            settings.skip = choice
            var engine = EyeEngine(now: start)
            _ = engine.advance(to: start.addingTimeInterval(60), active: true, away: false,
                               available: true, rules: settings)
            engine.snooze(settings)
            XCTAssertNotNil(engine.currentBreak)
            XCTAssertNil(engine.day.deferred)
        }
    }

    func testSnoozeAcrossMidnightBelongsToTheBreakStartDate() {
        let midnight = Calendar.current.startOfDay(for: start)
        var engine = EyeEngine(now: midnight.addingTimeInterval(-65))
        advance(&engine, by: 70)
        engine.snooze(rules)
        XCTAssertEqual(engine.archived.last?.deferred, 1)
        XCTAssertEqual(engine.archived.last?.countedBreaks, 0)
        XCTAssertNil(engine.day.deferred)
        advance(&engine, by: 320)
        XCTAssertEqual(engine.day.completed, 1)
        XCTAssertEqual(engine.day.completionRate, 100)
    }

    func testNextReminderRespectsPauseAndRepeatDelay() {
        var engine = EyeEngine(now: start)
        advance(&engine, by: 60)
        XCTAssertNil(engine.nextReminder(rules))
        engine.skip(rules)
        XCTAssertEqual(engine.nextReminder(rules), start.addingTimeInterval(360))
        engine.pause(until: start.addingTimeInterval(720))
        XCTAssertEqual(engine.nextReminder(rules), start.addingTimeInterval(720))
        engine.pause(until: nil)
        XCTAssertEqual(engine.nextReminder(rules), start.addingTimeInterval(360))
        var settings = rules
        settings.reminders = false
        XCTAssertNil(engine.nextReminder(settings))
    }

    func testSmartTimerUsesOnlyRecentActivityWithConfigurableGrace() {
        var window = ActivityWindow()
        var settings = rules
        settings.idleSeconds = 15
        let input = EyeSignals(pointerAge: 1, keyboardAge: .infinity, visualChange: false)
        let quiet = EyeSignals(pointerAge: 120, keyboardAge: 180, visualChange: false)
        XCTAssertEqual(window.idleRange(at: start, interval: 5, input: quiet, rules: settings),
                       start.addingTimeInterval(-5)..<start)
        XCTAssertEqual(window.idleRange(at: start, interval: 5, input: input, rules: settings),
                       start.addingTimeInterval(-5)..<start.addingTimeInterval(-1))
        XCTAssertNil(window.idleRange(at: start.addingTimeInterval(10), interval: 5, input: quiet, rules: settings))
        XCTAssertEqual(window.idleRange(at: start.addingTimeInterval(15), interval: 5, input: quiet, rules: settings),
                       start.addingTimeInterval(14)..<start.addingTimeInterval(15))
        settings.mode = .continuous
        XCTAssertNil(window.idleRange(at: start.addingTimeInterval(20), interval: 5, input: quiet, rules: settings))
        XCTAssertNotNil(window.idleRange(at: start.addingTimeInterval(300), interval: 280, input: input, rules: settings))
    }

    func testOldSavedDefaultsAndDailyHistoryStillLoad() throws {
        func legacy<T: Codable>(_ value: T, removing key: String) throws -> T {
            let data = try JSONEncoder().encode(value)
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            object.removeValue(forKey: key)
            return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: object))
        }
        var settings = rules
        settings.idleSeconds = 90
        settings.message = "休息 / Break"
        let restored = try legacy(settings, removing: "idleSeconds")
        XCTAssertEqual(restored.idleGrace, 60)
        XCTAssertEqual(restored.message, settings.message)
        var day = EyeDay(start: start)
        day.popups = 4
        day.completed = 3
        XCTAssertEqual(try legacy(day, removing: "deferred").completionRate, 75)
        XCTAssertNil(try legacy(EyeCheckpoint(date: start), removing: "snoozedUntil").snoozedUntil)
        XCTAssertEqual(BreakPlan.focus.applying(to: restored).workMinutes, 25)
        XCTAssertEqual(BreakPlan.short.applying(to: restored).message, settings.message)
    }

    func testHourlyTotalsRespectDSTAndRepeatedHour() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let dayStart = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        var day = EyeDay(start: dayStart)
        day.record(from: dayStart.addingTimeInterval(3600), seconds: 3660, working: true,
                   initial: 0, workSeconds: 3600)
        let hours = day.hours(calendar: calendar)
        XCTAssertEqual(hours.count, 25)
        XCTAssertEqual(hours[1].use, 3600)
        XCTAssertEqual(hours[2].use, 60)
        XCTAssertEqual(hours.reduce(0) { $0 + $1.peak }, day.peak)
        XCTAssertEqual(hours.reduce(0) { $0 + $1.use }, day.usage)
    }

    func testKeepAwakeIsSessionOnlyAndIndependentOfTheCover() {
        XCTAssertFalse(WakeChoice.cover.keepsAwake(covered: false))
        XCTAssertTrue(WakeChoice.cover.keepsAwake(covered: true))
        XCTAssertTrue(WakeChoice.untilQuit.keepsAwake(covered: false))
        XCTAssertNil(WakeChoice.untilQuit.deadline(from: start))
        XCTAssertNil(WakeChoice.cover.deadline(from: start))
        XCTAssertEqual(WakeChoice.twoHours.deadline(from: start), start.addingTimeInterval(7200))
        XCTAssertTrue(WakeChoice.halfHour.keepsAwake(covered: false))
    }
}
