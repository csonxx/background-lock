import Carbon.HIToolbox
import CoreGraphics
import Foundation
import XCTest
@testable import BackgroundLock

final class ReviewTests: XCTestCase {
    @MainActor
    func testHoldReturnDoesNotExposeRepeatsOrReleaseToBackground() async throws {
        let lock = LocalInputLock(password: Data("123456".utf8),
                                  policy: .init(allowOtherSoftware: false, codexPIDs: [101]),
                                  trial: true) { _ in }
        func key(_ keyCode: Int = kVK_Return, up: Bool = false, pid: Int64 = 0, repeating: Bool = false) throws
            -> LocalInputLock.Decision {
            let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(keyCode), keyDown: !up))
            event.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
            event.setIntegerValueField(.keyboardEventAutorepeat, value: repeating ? 1 : 0)
            event.flags = []
            return lock.filter(up ? .keyUp : .keyDown, event, secureInput: false)
        }
        _ = try key()
        _ = try key(up: true)
        for digit in [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6] {
            _ = try key(digit)
        }
        XCTAssertNotEqual(try key(), .update(.unlocked))
        XCTAssertEqual(try key(repeating: true), .block)
        XCTAssertEqual(try key(up: true, pid: 101), .pass)
        XCTAssertEqual(try key(kVK_ANSI_KeypadEnter, up: true), .block)
        XCTAssertEqual(try key(up: true), .update(.unlocked))
        XCTAssertEqual(try key(up: true), .block)
    }

    func testTooManyCharactersCannotBeAcceptedAsAnExactMatch() {
        var code = UnlockCode(password: Data(repeating: 49, count: 18))
        _ = code.keyDown(Int64(kVK_Return), now: 0)
        for _ in 0..<19 { _ = code.keyDown(Int64(kVK_ANSI_1), now: 1) }
        XCTAssertNotEqual(code.keyDown(Int64(kVK_Return), now: 2), .unlocked)
    }

    func testClockRollbackDoesNotReplacePreviousDayOrDoubleCount() {
        let midnight = Calendar.current.startOfDay(for: Date())
        var rules = EyeRules()
        rules.enabled = true
        var engine = EyeEngine(now: midnight.addingTimeInterval(-60))
        for offset in [0, 60, -30, 0, 60] {
            _ = engine.advance(to: midnight.addingTimeInterval(Double(offset)), active: true, away: false,
                               available: true, rules: rules)
        }
        XCTAssertEqual(engine.day.usage, 60)
        XCTAssertEqual(engine.archived.count, 1)
        XCTAssertEqual(engine.archived.last?.usage, 60)
        XCTAssertEqual(engine.clock.fatigue, 120.0 / 3600, accuracy: 0.000001)
    }

    func testHistoryRejectsStaleWriter() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let history = EyeHistory(directory: base)
        let start = Calendar.current.startOfDay(for: Date())
        var day = EyeDay(start: start)
        day.record(from: start, seconds: 60, working: true, initial: 0, workSeconds: 3600, restSeconds: 300)
        try history.save(day)
        XCTAssertThrowsError(try history.save(EyeDay(start: start)))
        XCTAssertEqual(try history.day(start: start)?.usage, 60)
    }

    func testRepeatDelayDoesNotSuppressNewCycleAfterFullRecovery() {
        var rules = EyeRules()
        rules.enabled = true
        rules.workMinutes = 1
        rules.restSeconds = 10
        let date = Calendar.current.startOfDay(for: Date())
        var engine = EyeEngine(now: date)
        engine.start(rules, manual: true)
        _ = engine.advance(to: date.addingTimeInterval(5), active: false, away: false, available: true, rules: rules)
        engine.skip(rules)
        let events = engine.advance(to: date.addingTimeInterval(65), active: true, away: false, available: true, rules: rules)
        XCTAssertEqual(events, [.reminder])
    }

    func testEyeCountdownDoesNotLoseFinalMinuteOnCallbackDelay() {
        var rules = EyeRules()
        rules.enabled = true
        rules.restSeconds = 20
        let date = Calendar.current.startOfDay(for: Date())
        var engine = EyeEngine(now: date)
        engine.start(rules, manual: true)
        let events = engine.advance(to: date.addingTimeInterval(80), active: true, away: false, available: true, rules: rules)
        XCTAssertEqual(events, [.finished])
        XCTAssertEqual(engine.day.usage, 60)
    }

    @MainActor
    func testPendingReleaseExpiresOrCancelsOnInterruption() async throws {
        for cause in ["timeout", "secure", "sleep", "tap", "otherKey"] {
            let input = LocalInputLock(password: Data("111111".utf8),
                                       policy: .init(allowOtherSoftware: false), trial: false) { _ in }
            func send(_ key: Int, type: CGEventType = .keyDown, time: Double = 1,
                      secure: Bool = false) throws -> LocalInputLock.Decision {
                let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key),
                                                  keyDown: type == .keyDown))
                event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
                event.flags = []
                return input.filter(type, event, secureInput: secure, now: time)
            }
            _ = try send(kVK_Return)
            for _ in 0..<6 { _ = try send(kVK_ANSI_1) }
            XCTAssertEqual(try send(kVK_ANSI_KeypadEnter), .update(.releasing))
            switch cause {
            case "sleep": input.interruptEntry()
            case "tap": _ = try send(kVK_Return, type: .tapDisabledByTimeout)
            case "secure": _ = try send(kVK_ANSI_KeypadEnter, type: .keyUp, secure: true)
            case "otherKey": _ = try send(kVK_ANSI_1)
            default: break
            }
            XCTAssertEqual(try send(kVK_ANSI_KeypadEnter, type: .keyUp, time: cause == "timeout" ? 16 : 2),
                           .block, cause)
            XCTAssertEqual(try send(kVK_Return, time: 17), .update(.typing(0)), cause)
        }
    }

    @MainActor
    func testCoverageOnlyRetriesUnknownResults() async {
        var transient: [Bool?] = [nil, true]
        XCTAssertTrue(LocalInputLock.confirmBasicInputCoverage { transient.removeFirst() })
        var missing: [Bool?] = [false, true]
        XCTAssertFalse(LocalInputLock.confirmBasicInputCoverage { missing.removeFirst() })
        XCTAssertEqual(missing.count, 1)
        var calls = 0
        XCTAssertFalse(LocalInputLock.confirmBasicInputCoverage { calls += 1; return nil })
        XCTAssertEqual(calls, 2)
    }

    func testOverlongPasswordCanBeCorrectedAndStillCountsAsFailureWhenSubmitted() {
        var code = UnlockCode(password: Data(repeating: 49, count: 18))
        _ = code.keyDown(Int64(kVK_Return), now: 0)
        for _ in 0..<20 { _ = code.keyDown(Int64(kVK_ANSI_1), now: 1) }
        XCTAssertEqual(code.feedback(now: 1), .tooLong)
        XCTAssertEqual(code.keyDown(Int64(kVK_Delete), now: 2), .tooLong)
        XCTAssertEqual(code.keyDown(Int64(kVK_Delete), now: 3), .typing(18))
        XCTAssertEqual(code.keyDown(Int64(kVK_Return), now: 4), .unlocked)
        _ = code.keyDown(Int64(kVK_Return), now: 5)
        for attempt in 1...5 {
            for _ in 0..<19 { _ = code.keyDown(Int64(kVK_ANSI_1), now: 6) }
            XCTAssertEqual(code.keyDown(Int64(kVK_Return), now: 6), attempt == 5 ? .wait(30) : .incorrect)
        }
    }

    func testDamagedHistoryIsSkippedInTrendsAndStopsExportBeforeOverwriting() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = EyeHistory(directory: base)
        let start = Calendar.current.startOfDay(for: Date())
        try store.save(EyeDay(start: start))
        let prior = start.addingTimeInterval(-86400)
        let damagedURL = base.appendingPathComponent("\(Int(prior.timeIntervalSince1970)).json")
        var damaged = EyeDay(start: prior)
        damaged.minutes[Int.max] = EyeMinute()
        let badData = try JSONEncoder().encode(damaged)
        try badData.write(to: damagedURL)
        for name in ["NaN", "inf", "0\(Int(start.timeIntervalSince1970))", "\(Int.max)"] {
            try badData.write(to: base.appendingPathComponent(name + ".json"))
        }
        var unreadable: [Date] = []
        let days = try store.summaries { unreadable.append($0) }
        XCTAssertEqual(days.map(\.id), [start])
        XCTAssertEqual(unreadable, [prior])
        XCTAssertThrowsError(try store.save(EyeDay(start: prior)))
        XCTAssertEqual(try Data(contentsOf: damagedURL), badData)
        let target = base.appendingPathComponent("old.csv")
        let old = Data("existing report".utf8)
        try old.write(to: target)
        XCTAssertThrowsError(try store.export(to: target))
        XCTAssertEqual(try Data(contentsOf: target), old)
    }

    func testPersistedRulesCannotCreateInvalidPickerRanges() {
        var rules = EyeRules()
        rules.firstHours = .max
        rules.secondHours = .min
        rules.restSeconds = 0
        rules.workMinutes = .max
        rules.repeatMinutes = -1
        rules.message = String(repeating: "字", count: 50)
        rules.validate()
        XCTAssertEqual(rules.firstHours, 23)
        XCTAssertEqual(rules.secondHours, 24)
        XCTAssertEqual(rules.workSeconds, 14400)
        XCTAssertEqual(rules.restSeconds, 10)
        XCTAssertEqual(rules.repeatMinutes, 1)
        XCTAssertEqual(rules.message.count, 48)
    }

    func testClockRollbackAcrossRelaunchDoesNotRebillSavedMinutes() {
        var rules = EyeRules()
        rules.enabled = true
        let start = Calendar.current.startOfDay(for: Date())
        var previous = EyeEngine(now: start)
        _ = previous.advance(to: start.addingTimeInterval(60), active: true, away: false,
                             available: true, rules: rules)
        var restored = EyeEngine(now: start, day: previous.day)
        restored.restore(previous.clock, rules: rules)
        for offset: Double in [30, 60, 120] {
            _ = restored.advance(to: start.addingTimeInterval(offset), active: true, away: false,
                                 available: true, rules: rules)
        }
        XCTAssertEqual(restored.day.usage, 120)
        XCTAssertTrue(restored.day.minutes.values.allSatisfy { $0.use <= 60 })
    }
}
