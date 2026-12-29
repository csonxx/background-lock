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

    func testProportionalWorkAndExplicitRest() {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        var settings = rules
        settings.workMinutes = 100
        advance(&engine, settings, 35 * 60)
        XCTAssertEqual(engine.percent, 35)
        advance(&engine, settings, 60, active: false, away: true)
        XCTAssertEqual(engine.clock.fatigue, 0.35 * 0.8 * 0.8, accuracy: 1e-9)
        advance(&engine, settings, 240, active: false, away: true)
        XCTAssertEqual(engine.percent, 0)
        XCTAssertEqual(engine.day.usage, 2100)
        XCTAssertEqual(engine.day.reminders, 0)
    }

    func testSmartRecoveryMatchesTheCurveAndMinuteHistory() throws {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        // At the end of the one-minute grace period, 48 minutes have been charged.
        advance(&engine, rules, 48 * 60)
        for seconds in [768, 816, 864, 912, 1450, 1988, 2525, 3063] {
            advance(&engine, rules, 60, active: false)
            XCTAssertEqual(engine.remaining(rules), min(seconds, 42 * 60))
            XCTAssertEqual(engine.accumulatedSeconds, 48 * 60)
            let minute = Int(engine.clock.date.timeIntervalSince1970 / 60) - 1
            XCTAssertEqual(engine.day.minutes[minute]?.percentage, engine.percent)
        }
        advance(&engine, rules, 59, active: false)
        XCTAssertGreaterThan(engine.clock.fatigue, 0)
        XCTAssertEqual(engine.accumulatedSeconds, 48 * 60)
        advance(&engine, rules, 1, active: false)
        XCTAssertEqual(engine.accumulatedSeconds, 0)
        XCTAssertEqual(engine.remaining(rules), 3600)
        XCTAssertEqual(engine.day.usage, 48 * 60)
    }

    func testSmartRecoveryAtEverySecondIncludingDelayedSamples() {
        var each = EyeEngine(now: midnight, calendar: calendar)
        advance(&each, rules, 41 * 60) // 40 minutes of input plus the grace period.
        let anchor = each.clock.fatigue
        var batched = each
        var last = 60
        for idle in 61...600 {
            let previous = each.clock.fatigue
            advance(&each, rules, 1, active: false)
            XCTAssertLessThan(each.clock.fatigue, previous)
            XCTAssertEqual(each.accumulatedSeconds, idle == 600 ? 0 : 2460)
            if [61, 90, 299, 300, 301, 599, 600].contains(idle) {
                advance(&batched, rules, idle - last, active: false)
                last = idle
                let expected = anchor * (1 - Double(min(idle, 300) - 60) / 3600)
                    * Double(min(300, 600 - idle)) / 300
                XCTAssertEqual(each.clock.fatigue, expected, accuracy: 1e-10)
                XCTAssertEqual(batched.clock.fatigue, expected, accuracy: 1e-10)
                XCTAssertEqual(batched.nextReminder(rules), each.nextReminder(rules))
            }
        }
        XCTAssertEqual(batched.day.minutes.mapValues(\.percentage), each.day.minutes.mapValues(\.percentage))
    }

    func testSecondThresholdsPersistAndOverrideLegacyMinutes() throws {
        var plan = rules
        plan.fullIdleMinutes = 5
        plan.idleSeconds = 17
        plan.fasterIdleSeconds = 53
        plan.fullIdleSeconds = 97
        let decoded = try JSONDecoder().decode(EyeRules.self, from: JSONEncoder().encode(plan))
        XCTAssertEqual(decoded.idleGrace, 17)
        XCTAssertEqual(decoded.fasterAfter, 53)
        XCTAssertEqual(decoded.idleReset, 97)
        var engine = EyeEngine(now: midnight, calendar: calendar)
        advance(&engine, decoded, 1800)
        advance(&engine, decoded, 36, active: false)
        XCTAssertEqual(engine.clock.fatigue, 0.495, accuracy: 1e-9)
        advance(&engine, decoded, 22, active: false)
        XCTAssertEqual(engine.clock.fatigue, 0.2475, accuracy: 1e-9)
        advance(&engine, decoded, 21, active: false)
        XCTAssertEqual(engine.accumulatedSeconds, 1800)
        advance(&engine, decoded, 1, active: false)
        XCTAssertEqual(engine.accumulatedSeconds, 0)
        plan.fullIdleSeconds = .min
        plan.fasterIdleSeconds = .max
        XCTAssertEqual(plan.idleReset, 19)
        XCTAssertEqual(plan.fasterAfter, 18)
    }

    func testIdleThenCoverUsesRemainingLoadAndOwnRestDuration() {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        advance(&engine, rules, 12 * 60)
        advance(&engine, rules, 180, active: false)
        let start = engine.clock.fatigue
        advance(&engine, rules, 60, away: true)
        XCTAssertEqual(engine.clock.fatigue, start * 0.64, accuracy: 1e-9)
        advance(&engine, rules, 239, away: true)
        XCTAssertEqual(engine.accumulatedSeconds, 720)
        advance(&engine, rules, 1, away: true)
        XCTAssertEqual(engine.accumulatedSeconds, 0)
        XCTAssertEqual(engine.day.usage, 720)
    }

    func testTenMinutesTypingAndFiveMinutesReadingStillTriggersReminder() {
        var engine = EyeEngine(now: midnight, calendar: calendar)
        for _ in 0..<6 {
            XCTAssertTrue(advance(&engine, rules, 660).isEmpty)
            advance(&engine, rules, 240, active: false)
        }
        XCTAssertEqual(engine.accumulatedSeconds, 3960)
        let remaining = engine.remaining(rules)
        XCTAssertTrue((1...600).contains(remaining))
        XCTAssertEqual(advance(&engine, rules, remaining).last, .reminder)
    }

    func testShortPausesCannotPostponeTheCumulativeLimit() {
        var rules = self.rules
        rules.workMinutes = 120
        rules.limitMinutes = 90
        var engine = EyeEngine(now: midnight, calendar: calendar)
        // Seven minutes of input, one minute of grace, two minutes of recovery.
        for _ in 0..<11 {
            XCTAssertTrue(advance(&engine, rules, 8 * 60).isEmpty)
            XCTAssertTrue(advance(&engine, rules, 2 * 60, active: false).isEmpty)
        }
        XCTAssertEqual(engine.accumulatedSeconds, 88 * 60)
        XCTAssertLessThan(engine.percent, 75)
        XCTAssertEqual(engine.nextReminder(rules), engine.clock.date.addingTimeInterval(120))
        var disabled = rules
        disabled.limitEnabled = false
        var withoutLimit = engine
        XCTAssertTrue(advance(&withoutLimit, disabled, 120).isEmpty)
        XCTAssertNil(withoutLimit.currentBreak)
        XCTAssertEqual(advance(&engine, rules, 119), [.advance])
        XCTAssertEqual(advance(&engine, rules, 1), [.reminder])
        XCTAssertEqual(engine.accumulatedSeconds, 90 * 60)
        XCTAssertEqual(engine.currentBreak?.reachedLimit, true)
        XCTAssertLessThan(engine.percent, 75)
        XCTAssertEqual(advance(&engine, rules, 300), [.finished])
        XCTAssertEqual(engine.accumulatedSeconds, 0)
        XCTAssertEqual(engine.nextReminder(rules), engine.clock.date.addingTimeInterval(90 * 60))
        XCTAssertEqual(engine.day.usage, 90 * 60)
    }

    func testLimitHonorsSkipSnoozeAndPauseWithoutDuplicateReminders() {
        var settings = rules
        settings.limitMinutes = 2
        var engine = EyeEngine(now: midnight, calendar: calendar)
        XCTAssertEqual(advance(&engine, settings, 120), [.advance, .reminder])
        advance(&engine, settings, 20)
        XCTAssertEqual(engine.percent, 2)
        XCTAssertTrue(engine.canSnooze(settings))
        engine.skip(settings)
        XCTAssertEqual(engine.accumulatedSeconds, 120)
        XCTAssertTrue(advance(&engine, settings, 299).isEmpty)
        XCTAssertEqual(advance(&engine, settings, 1), [.reminder])
        engine.snooze(settings)
        XCTAssertEqual(engine.accumulatedSeconds, 420)
        XCTAssertTrue(advance(&engine, settings, 299).isEmpty)
        XCTAssertEqual(advance(&engine, settings, 1), [.reminder])
        engine.skip(settings)
        engine.pause(until: engine.clock.date.addingTimeInterval(600))
        XCTAssertTrue(advance(&engine, settings, 599).isEmpty)
        XCTAssertEqual(advance(&engine, settings, 1), [.reminder])
        XCTAssertEqual(engine.day.reminders, 4)
        XCTAssertTrue(advance(&engine, settings, 300, away: true).isEmpty)
        XCTAssertEqual(engine.accumulatedSeconds, 0)
        XCTAssertFalse(engine.reachedLimit(settings))
    }

    func testLimitAndFatigueCoincideOnceAndRespectUnavailableScreens() {
        var settings = rules
        settings.limitMinutes = 1
        settings.workMinutes = 1
        settings.style = .notification
        var engine = EyeEngine(now: midnight, calendar: calendar)
        XCTAssertTrue(advance(&engine, settings, 60, available: false).isEmpty)
        XCTAssertEqual(advance(&engine, settings, 1), [.reminder])
        XCTAssertTrue(advance(&engine, settings, 299).isEmpty)
        XCTAssertEqual(advance(&engine, settings, 1), [.reminder])
        XCTAssertEqual(engine.day.reminders, 2)
        XCTAssertEqual(engine.day.popups, 0)
    }

    func testLimitPersistsThroughMidnightAndRestartDuringRecovery() throws {
        var engine = EyeEngine(now: midnight.addingTimeInterval(-180), calendar: calendar)
        advance(&engine, rules, 300)
        XCTAssertEqual(engine.day.usage, 120)
        XCTAssertEqual(engine.accumulatedSeconds, 300)
        advance(&engine, rules, 60, active: false)
        let data = try JSONEncoder().encode(engine.clock)
        let saved = try JSONDecoder().decode(EyeCheckpoint.self, from: data)
        var restored = EyeEngine(now: engine.clock.date.addingTimeInterval(60), day: engine.day, calendar: calendar)
        restored.restore(saved, rules: rules)
        XCTAssertEqual(restored.clock.fatigue, engine.clock.fatigue, accuracy: 0.000001)
        XCTAssertEqual(restored.accumulatedSeconds, 300)
        advance(&restored, rules, 479, active: false)
        XCTAssertEqual(restored.accumulatedSeconds, 300)
        advance(&restored, rules, 1, active: false)
        XCTAssertEqual(restored.accumulatedSeconds, 0)
        XCTAssertEqual(restored.percent, 0)
        XCTAssertEqual(restored.day.usage, 120)
    }

    func testCustomIdleAndUsageThresholdsAreBoundedAndBackwardCompatible() throws {
        var settings = try JSONDecoder().decode(EyeRules.self, from: JSONEncoder().encode(rules))
        XCTAssertTrue(settings.usesLimit)
        XCTAssertEqual(settings.maximumMinutes, 90)
        XCTAssertEqual(settings.idleGrace, 60)
        XCTAssertEqual(settings.fasterAfter, 300)
        XCTAssertEqual(settings.idleReset, 600)
        settings.workMinutes = 120
        XCTAssertEqual(settings.maximumMinutes, 120)
        settings.limitEnabled = false
        settings.limitMinutes = 135
        settings.fullIdleMinutes = 7
        settings.idleSeconds = 120
        let restored = try JSONDecoder().decode(EyeRules.self, from: JSONEncoder().encode(settings))
        XCTAssertFalse(restored.usesLimit)
        XCTAssertEqual(restored.maximumMinutes, 135)
        XCTAssertEqual(restored.recoverySeconds, 300)
        settings.limitMinutes = -1
        settings.fullIdleMinutes = 1
        XCTAssertEqual(settings.maximumMinutes, 1)
        XCTAssertEqual(settings.idleReset, 180)
        settings.limitMinutes = .max
        settings.fullIdleMinutes = .max
        XCTAssertEqual(settings.maximumMinutes, 1440)
        XCTAssertEqual(settings.idleReset, 3600)
    }

    func testReturningInputDoesNotEraseTheEndOfAnIdlePeriod() {
        var rules = self.rules
        rules.fullIdleMinutes = 5
        let input = EyeSignals(pointerAge: .infinity, keyboardAge: 0, visualChange: false)
        let quiet = EyeSignals(pointerAge: .infinity, keyboardAge: .infinity, visualChange: false)
        for duration in [299, 300] {
            var window = ActivityWindow()
            var engine = EyeEngine(now: midnight, calendar: calendar)
            advance(&engine, rules, 120)
            let last = engine.clock.date
            _ = window.idleRange(at: last, interval: 5, input: input, rules: rules)
            for offset in stride(from: 5, through: 300, by: 5) {
                let now = last.addingTimeInterval(Double(offset))
                let next = EyeSignals(pointerAge: .infinity, keyboardAge: Double(300 - duration), visualChange: false)
                let idle = window.idleRange(at: now, interval: 5, input: offset == 300 ? next : quiet, rules: rules)
                if let idle {
                    XCTAssertEqual(idle.lowerBound, engine.clock.date)
                    advance(&engine, rules, Int(idle.upperBound.timeIntervalSince(idle.lowerBound)), active: false)
                }
                advance(&engine, rules, Int(now.timeIntervalSince(engine.clock.date)))
            }
            XCTAssertEqual(engine.accumulatedSeconds, duration == 300 ? 0 : 181)
        }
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
        XCTAssertEqual(monitor.engine.percent, 36)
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
        XCTAssertEqual(restored.percent, 50)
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
