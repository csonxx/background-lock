import Foundation
import XCTest
@testable import BackgroundLock

final class FixedIntervalTests: XCTestCase {
    private let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_728_000_000))
        .addingTimeInterval(9 * 3600)
    private var rules: EyeRules {
        var rules = EyeRules()
        rules.enabled = true
        rules.mode = .fixed
        // A saved cap and disabled input sources must not affect the fixed timer.
        rules.limitMinutes = 1
        rules.keyboard = false
        rules.pointer = false
        return rules
    }

    func testThreeMinutesWithoutInputMovesOnlyTheSmartDeadline() {
        // Work from 13:47 to 14:35, then read without input until 14:38.
        let date = start.addingTimeInterval((4 * 60 + 47) * 60)
        let input = EyeSignals(pointerAge: 0, keyboardAge: .infinity, visualChange: false)
        let quiet = EyeSignals(pointerAge: .infinity, keyboardAge: .infinity, visualChange: false)
        for mode in [EyeRules.Mode.smart, .fixed] {
            var plan = EyeRules()
            plan.enabled = true
            plan.mode = mode
            var tracker = ActivityWindow()
            var engine = EyeEngine(now: date)
            _ = tracker.idleRange(at: date, interval: 5, input: input, rules: plan)
            for seconds in stride(from: 5, through: 51 * 60, by: 5) {
                let now = date.addingTimeInterval(Double(seconds))
                let idle = tracker.idleRange(at: now, interval: 5,
                                             input: seconds <= 48 * 60 ? input : quiet, rules: plan)
                _ = engine.advance(to: now, active: idle == nil, away: false, available: true, rules: plan)
                if seconds == 48 * 60 {
                    XCTAssertEqual(engine.nextReminder(plan), date.addingTimeInterval(3600))
                }
            }
            XCTAssertEqual(engine.day.usage, mode == .smart ? 49 * 60 : 51 * 60)
            XCTAssertEqual(engine.nextReminder(plan), date.addingTimeInterval(mode == .smart ? 3818 : 3600))
        }
    }

    func testNoInputNoFatigueTwoCompleteCycles() throws {
        let rules = rules
        let quiet = EyeSignals(pointerAge: .infinity, keyboardAge: .infinity, visualChange: false)
        var window = ActivityWindow()
        var engine = EyeEngine(now: start)
        var events: [EyeEngine.Event] = []
        for t in stride(from: 5, through: 7800, by: 5) {
            let now = start.addingTimeInterval(Double(t))
            XCTAssertNil(window.idleRange(at: now, interval: 5, input: quiet, rules: rules))
            events += engine.advance(to: now, active: false, away: false, available: true, rules: rules)
            if t < 3600 {
                XCTAssertEqual(engine.nextReminder(rules), start.addingTimeInterval(3600))
            } else if t < 3900 {
                XCTAssertEqual(engine.currentBreak?.remaining(now), 3900 - t)
            } else if t < 7500 {
                XCTAssertEqual(engine.nextReminder(rules), start.addingTimeInterval(7500))
            }
        }
        XCTAssertEqual(events, [.advance, .reminder, .finished, .advance, .reminder, .finished])
        XCTAssertEqual(engine.day.usage, 7200)
        XCTAssertEqual(engine.day.completed, 2)
        XCTAssertEqual(engine.day.peak, 0)
        XCTAssertTrue(engine.day.minutes.values.allSatisfy { $0.fixed == true && $0.peak == 0 && $0.percentage == 0 })
        XCTAssertEqual(engine.clock.fatigue, 0)
        XCTAssertNil(engine.clock.recovery)
        XCTAssertEqual(engine.remaining(rules), 3600)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = EyeHistory(directory: folder)
        try store.save(engine.day)
        let file = folder.appendingPathComponent("example.csv")
        try store.export(to: file)
        let rows = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(rows.count, 131)
        XCTAssertTrue(rows[1].hasSuffix(",,1,60,0"))
    }

    func testDelayedTimerAfterEndBillsOnlyNextWorkAndDoesNotBurst() {
        var engine = EyeEngine(now: start)
        let rules = rules
        func tick(_ seconds: Int, available: Bool = true) -> [EyeEngine.Event] {
            engine.advance(to: start.addingTimeInterval(Double(seconds)), active: false, away: false,
                           available: available, rules: rules)
        }
        XCTAssertEqual(tick(3300), [])
        XCTAssertEqual(tick(3420), [])
        XCTAssertEqual(engine.nextReminder(rules), start.addingTimeInterval(3600))
        XCTAssertEqual(tick(3600, available: false), [])
        XCTAssertEqual(tick(3900), [.reminder])
        XCTAssertEqual(engine.currentBreak?.duration, 300)
        XCTAssertEqual(tick(4320), [.finished])
        XCTAssertEqual(engine.day.usage, 4020)
        XCTAssertEqual(engine.accumulatedSeconds, 120)
        XCTAssertEqual(engine.nextReminder(rules), start.addingTimeInterval(7800))
        XCTAssertEqual(engine.day.reminders, 1)
    }

    func testShortAbsencePausesAndLongAbsenceRestartsAcrossCheckpoints() throws {
        let rules = rules
        var engine = EyeEngine(now: start)
        func step(_ seconds: Int, away: Bool) {
            _ = engine.advance(to: engine.clock.date.addingTimeInterval(Double(seconds)),
                               active: false, away: away, available: true, rules: rules)
        }
        step(2400, away: false)
        step(60, away: true)
        XCTAssertEqual(engine.remaining(rules), 1200)
        step(60, away: false)
        step(100, away: true)
        let saved = try JSONDecoder().decode(EyeCheckpoint.self, from: JSONEncoder().encode(engine.clock))
        engine = EyeEngine(now: engine.clock.date.addingTimeInterval(199), day: engine.day)
        engine.restore(saved, rules: rules)
        XCTAssertEqual(engine.remaining(rules), 1140)
        step(1, away: true)
        XCTAssertEqual(engine.remaining(rules), 3600)
        XCTAssertEqual(engine.day.usage, 2460)
        XCTAssertNil(engine.clock.recovery)
        XCTAssertEqual(engine.day.reminders, 0)
    }

    @MainActor func testLockDuringBreakIncludesRestAlreadyTaken() async {
        let rules = rules
        var engine = EyeEngine(now: start)
        var now = start.addingTimeInterval(3600)
        XCTAssertEqual(engine.advance(to: now, active: false, away: false,
                                      available: true, rules: rules), [.reminder])
        let monitor = EyeMonitor(engine: engine, readDate: { now })
        monitor.rules = rules
        now.addTimeInterval(240)
        monitor.setAway(.screenLock, true)
        now.addTimeInterval(30)
        monitor.setAway(.display, true)
        monitor.setAway(.screenLock, false)
        now.addTimeInterval(30)
        monitor.setAway(.display, false)
        XCTAssertNil(monitor.engine.currentBreak)
        XCTAssertEqual(monitor.engine.day.usage, 3600)
        XCTAssertEqual(monitor.engine.remaining(rules), 3600)
        XCTAssertEqual(monitor.engine.day.completed, 0)
        XCTAssertEqual(monitor.engine.day.skipped, 1)
    }

    func testPauseSnoozeAndSkipUseExplicitDeadlines() {
        var rules = rules
        rules.workMinutes = 1
        rules.restSeconds = 20
        var engine = EyeEngine(now: start)
        func tick(_ seconds: Int) -> [EyeEngine.Event] {
            engine.advance(to: start.addingTimeInterval(Double(seconds)), active: false, away: false,
                           available: true, rules: rules)
        }
        engine.pause(until: start.addingTimeInterval(120))
        XCTAssertEqual(tick(60), [])
        XCTAssertEqual(tick(120), [.reminder])
        XCTAssertTrue(engine.canSnooze(rules))
        engine.snooze(rules)
        XCTAssertEqual(tick(419), [])
        XCTAssertEqual(tick(420), [.reminder])
        engine.skip(rules)
        XCTAssertEqual(engine.day.deferred, 1)
        XCTAssertEqual(engine.day.skipped, 1)
        XCTAssertEqual(tick(479), [])
        XCTAssertEqual(tick(480), [.reminder])
        XCTAssertEqual(tick(500), [.finished])
        XCTAssertEqual(engine.day.completed, 1)
    }

    func testNotificationOnlyCountsBreakTimeWithoutClaimingCompliance() {
        var rules = rules
        rules.style = .notification
        rules.workMinutes = 25
        var engine = EyeEngine(now: start)
        func tick(_ seconds: Int) -> [EyeEngine.Event] {
            engine.advance(to: start.addingTimeInterval(Double(seconds)), active: true, away: false,
                           available: true, rules: rules)
        }
        XCTAssertEqual(tick(1500), [.reminder])
        XCTAssertEqual(engine.currentBreak?.style, .notification)
        XCTAssertEqual(tick(1800), [.finished])
        XCTAssertEqual(tick(3300), [.reminder])
        engine.interrupt()
        XCTAssertEqual(engine.day.reminders, 2)
        XCTAssertEqual(engine.day.usage, 3000)
        XCTAssertEqual(engine.day.popups, 0)
        XCTAssertEqual(engine.day.skipped, 0)
        XCTAssertEqual(engine.day.completed, 0)
        XCTAssertNil(engine.day.completionRate)
    }

    func testSwitchRetainsHistoryAndSettingsButNotFatigue() throws {
        var rules = rules
        rules.mode = .smart
        rules.dock = true
        var engine = EyeEngine(now: start)
        _ = engine.advance(to: start.addingTimeInterval(45), active: true, away: false,
                           available: true, rules: rules)
        XCTAssertGreaterThan(engine.percent, 0)
        let old = engine.clock
        rules.mode = .fixed
        engine.syncMode(rules)
        XCTAssertFalse(rules.usesLimit)
        XCTAssertTrue(rules.showsNext)
        XCTAssertFalse(rules.showsDockFatigue)
        XCTAssertEqual(engine.percent, 0)
        XCTAssertEqual(engine.remaining(rules), 3600)
        XCTAssertEqual(engine.day.usage, 45)
        var restored = EyeEngine(now: old.date)
        restored.restore(old, rules: rules)
        XCTAssertEqual(restored.remaining(rules), 3600)
        let decoded = try JSONDecoder().decode(EyeRules.self, from: JSONEncoder().encode(rules))
        XCTAssertEqual(decoded.mode, .fixed)
        XCTAssertEqual(decoded.maximumMinutes, 1)
        rules.mode = .continuous
        engine.syncMode(rules)
        XCTAssertTrue(rules.showsDockFatigue)
        XCTAssertTrue(rules.usesLimit)
        XCTAssertEqual(engine.remaining(rules), 60)
        XCTAssertNil(engine.clock.fixedRestSeconds)
    }
}
