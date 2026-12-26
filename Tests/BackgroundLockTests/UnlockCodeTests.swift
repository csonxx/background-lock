import Carbon.HIToolbox
import CoreGraphics
import Foundation
import XCTest
@testable import BackgroundLock

final class UnlockCodeTests: XCTestCase {
    func testEmergencyExitRequiresEightUninterruptedSeconds() {
        var hold = RescueSwitch.Hold()
        let chord: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
        for second in 0...7 {
            XCTAssertFalse(hold.triggered(flags: chord, now: Double(second)))
        }
        XCTAssertFalse(hold.triggered(flags: chord.subtracting(.maskShift), now: 7.9))
        XCTAssertFalse(hold.triggered(flags: chord, now: 8))
        XCTAssertFalse(hold.triggered(flags: chord, now: 20))
        for step in 1...31 {
            XCTAssertFalse(hold.triggered(flags: chord, now: 20 + Double(step) / 4))
        }
        XCTAssertTrue(hold.triggered(flags: chord.union(.maskAlphaShift), now: 28))
    }

    func testTrialFallbackFiresWithoutPumpingTheMainRunLoop() {
        let signal = DispatchSemaphore(value: 0)
        let expired = ProcessInfo.processInfo.systemUptime - 3
        let rescue = RescueSwitch(allowChord: false, trialDeadline: expired) { signal.signal() }
        defer { rescue.stop() }
        XCTAssertEqual(signal.wait(timeout: .now() + 2), .success)
    }

    func testStoppingRescueCancelsPendingTrialExit() {
        let signal = DispatchSemaphore(value: 0)
        let deadline = ProcessInfo.processInfo.systemUptime - 1.8
        let rescue = RescueSwitch(allowChord: false, trialDeadline: deadline) { signal.signal() }
        rescue.stop()
        XCTAssertEqual(signal.wait(timeout: .now() + 0.5), .timedOut)
    }

    func testIdleCheckRespectsRecentInputAndSecureInput() {
        XCTAssertEqual(AppDelegate.nextIdleCheck(idle: 50, ready: true), 250)
        XCTAssertEqual(AppDelegate.nextIdleCheck(idle: 300, ready: false), 10)
        XCTAssertEqual(AppDelegate.nextIdleCheck(idle: .infinity, ready: true), 10)
        XCTAssertNil(AppDelegate.nextIdleCheck(idle: 300, ready: true))
    }

    func testEntryRequiresReturnAndResetsOnInterruption() {
        var code = UnlockCode(password: Data("123456".utf8))
        XCTAssertNil(code.keyDown(Int64(kVK_ANSI_1), now: 0))
        XCTAssertEqual(code.keyDown(Int64(kVK_Return), now: 1), .typing(0))
        XCTAssertEqual(code.keyDown(Int64(kVK_ANSI_1), now: 2), .typing(1))
        code.cancelEntry()
        XCTAssertNil(code.keyDown(Int64(kVK_ANSI_2), now: 3))
        XCTAssertEqual(code.keyDown(Int64(kVK_Return), now: 4), .typing(0))
        XCTAssertEqual(code.keyDown(Int64(kVK_ANSI_2), now: 5), .typing(1))
        XCTAssertEqual(code.feedback(now: 20), .idle)
        XCTAssertNil(code.keyDown(Int64(kVK_ANSI_3), now: 21))
        XCTAssertEqual(code.keyDown(Int64(kVK_Return), now: 22), .typing(0))
        XCTAssertEqual(code.keyDown(Int64(kVK_Escape), now: 23), .idle)
    }

    func testDeleteAndSubmitPasswordWithBothKeyboards() {
        var code = UnlockCode(password: Data("123456".utf8))
        XCTAssertEqual(code.keyDown(Int64(kVK_Return), now: 0), .typing(0))
        for key in [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_7] {
            _ = code.keyDown(Int64(key), now: 1)
        }
        XCTAssertEqual(code.keyDown(Int64(kVK_Delete), now: 1), .typing(5))
        XCTAssertEqual(code.keyDown(Int64(kVK_ANSI_Keypad6), now: 1), .typing(6))
        XCTAssertEqual(code.keyDown(Int64(kVK_ANSI_KeypadEnter), now: 1), .unlocked)
    }

    func testPasswordAttemptsAreThrottled() {
        var code = UnlockCode(password: Data("123456".utf8))
        XCTAssertEqual(code.keyDown(Int64(kVK_Return), now: 0), .typing(0))
        for attempt in 1...5 {
            _ = code.keyDown(Int64(kVK_ANSI_0), now: 1)
            let result = code.keyDown(Int64(kVK_Return), now: 1)
            XCTAssertEqual(result, attempt == 5 ? .wait(30) : .incorrect)
        }
        XCTAssertEqual(code.keyDown(Int64(kVK_ANSI_1), now: 10), .wait(21))
        code.cancelEntry()
        XCTAssertEqual(code.feedback(now: 30.1), .wait(1))
        XCTAssertEqual(code.feedback(now: 31), .idle)
        XCTAssertEqual(code.keyDown(Int64(kVK_Return), now: 31), .typing(0))
        XCTAssertEqual(code.keyDown(Int64(kVK_ANSI_1), now: 31), .typing(1))
    }

    func testPasswordValidationRejectsUnsupportedInput() {
        XCTAssertFalse(UnlockCode.isValid(Data("12345".utf8)))
        XCTAssertFalse(UnlockCode.isValid(Data("123456x".utf8)))
        XCTAssertFalse(UnlockCode.isValid(Data("1234567890123".utf8)))
        XCTAssertTrue(UnlockCode.isValid(Data("123456".utf8)))
    }
}
