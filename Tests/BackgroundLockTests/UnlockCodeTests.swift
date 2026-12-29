import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Security
import XCTest
@testable import BackgroundLock

final class UnlockCodeTests: XCTestCase {
    func testOnlyItemNotFoundMeansPasswordIsMissing() {
        XCTAssertEqual(PasswordStatus(result: errSecSuccess), .legacy)
        XCTAssertEqual(PasswordStatus(result: errSecItemNotFound), .missing)
        for error in [errSecInteractionNotAllowed, errSecAuthFailed, errSecNotAvailable, errSecUserCanceled] {
            XCTAssertEqual(PasswordStatus(result: error), .unavailable)
        }
    }

    @MainActor func testPasswordStatusFollowsSuccessfulSaveAndIgnoresStaleChecks() async throws {
        let app = AppDelegate()
        let state = app.controls
        XCTAssertEqual(state.passwordStatus, .checking)
        XCTAssertNil(state.passwordStatus.action)
        await state.refreshPasswordStatus { .missing }.value
        XCTAssertEqual(state.passwordStatus, .missing)
        let value = Data("demo".utf8)
        XCTAssertNil(try app.finishPasswordSetup(nil) { _ in XCTFail("Cancelled setup must not save"); throw CancellationError() })
        XCTAssertThrowsError(try app.finishPasswordSetup(value) { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertEqual(state.passwordStatus, .missing)
        let pending = state.refreshPasswordStatus { .missing }
        let saved = try app.finishPasswordSetup(value) { try PasswordVerifier(password: $0) }
        XCTAssertTrue(try XCTUnwrap(saved).matches(value))
        XCTAssertEqual(state.passwordStatus, .configured)
        await pending.value
        XCTAssertEqual(state.passwordStatus, .configured)
        XCTAssertNil(try app.finishPasswordSetup(nil) { _ in XCTFail("Cancelled change must not save"); throw CancellationError() })
        XCTAssertThrowsError(try app.finishPasswordSetup(value) { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertEqual(state.passwordStatus, .configured)
        await state.refreshPasswordStatus { .unavailable }.value
        XCTAssertEqual(state.passwordStatus.action, tr("pin.retry"))
        await state.refreshPasswordStatus { .configured }.value
        XCTAssertEqual(state.passwordStatus.action, tr("pin.change"))
        await state.refreshPasswordStatus { .missing }.value
        XCTAssertEqual(state.passwordStatus.action, tr("pin.action"))
    }

    @MainActor func testPasswordMenuAndDialogTrackStateInEveryLanguage() async throws {
        _ = NSApplication.shared
        let localization = Localization.shared
        let previous = localization.choice
        defer { localization.select(previous, defaults: nil) }
        let app = AppDelegate()
        let state = app.controls
        for language in LanguageChoice.supported {
            localization.select(language, defaults: nil)
            state.recordPasswordStatus(.missing)
            let menu = app.makeMenu(isLocked: false)
            let item = try XCTUnwrap(menu.item(withTitle: tr("pin.menu")))
            XCTAssertEqual(state.passwordStatus.action, tr("pin.action"))
            state.recordPasswordStatus(.legacy)
            XCTAssertEqual(state.passwordStatus.action, tr("pin.change"))
            XCTAssertTrue(app.validateMenuItem(item))
            XCTAssertEqual(item.title, tr("pin.changeTitle") + "…")
            XCTAssertNotEqual(state.passwordStatus.label, PasswordStatus.configured.label)
            state.recordPasswordStatus(.configured)
            XCTAssertTrue(app.validateMenuItem(item))
            XCTAssertEqual(item.title, tr("pin.changeTitle") + "…")
            XCTAssertNotEqual(item.title, tr("pin.menu"))
            XCTAssertEqual(state.passwordStatus.action, tr("pin.change"))
            XCTAssertNotEqual(state.passwordStatus.label, PasswordStatus.missing.label)
            XCTAssertEqual(SetupDialog.Purpose.changePassword.button, tr("pin.saveNew"))
            XCTAssertFalse(SetupDialog.Purpose.password(tr("pin.cover")).changingPassword)
            XCTAssertFalse(SetupDialog.Purpose.trial("123456").changingPassword)
            if language == .chinese {
                XCTAssertEqual(state.passwordStatus.label, "已设置")
                XCTAssertEqual(state.passwordStatus.action, "修改密码")
                XCTAssertEqual(item.title, "修改解锁密码…")
            }
            state.recordPasswordStatus(.unavailable)
            XCTAssertTrue(app.validateMenuItem(item))
            XCTAssertTrue(item.title.contains(tr("pin.retry")))
            state.recordPasswordStatus(.checking)
            XCTAssertFalse(app.validateMenuItem(item))
        }
    }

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

    func testCustomEmergencyShortcutNeedsItsOwnModifiersKeyAndDuration() {
        var settings = CoverSettings()
        settings.flags = [.maskControl, .maskShift]
        settings.key = CGKeyCode(kVK_ANSI_K)
        settings.holdSeconds = 3
        XCTAssertEqual(settings.shortcut, "⌃⇧K")
        var hold = RescueSwitch.Hold(settings: settings)
        let pressed: (CGKeyCode) -> Bool = { $0 == CGKeyCode(kVK_ANSI_K) }
        for second in 0...8 {
            XCTAssertFalse(hold.triggered(flags: CoverSettings.modifierMask, now: Double(second), keyDown: pressed))
        }
        for second in 9...11 {
            XCTAssertFalse(hold.triggered(flags: settings.flags, now: Double(second), keyDown: pressed))
        }
        XCTAssertFalse(hold.triggered(flags: settings.flags, now: 12, keyDown: { _ in false }))
        for second in 13...15 {
            XCTAssertFalse(hold.triggered(flags: settings.flags, now: Double(second), keyDown: pressed))
        }
        XCTAssertTrue(hold.triggered(flags: settings.flags.union(.maskAlphaShift), now: 16, keyDown: pressed))
    }

    func testCoverSettingsValidateCombinationsAndRanges() {
        var value = CoverSettings()
        XCTAssertTrue(value.isValid)
        XCTAssertEqual(value.shortcut, "⌃⌥⇧⌘")
        XCTAssertEqual(value.holdSeconds, 8)
        XCTAssertEqual(value.idleInterval, 300)
        XCTAssertEqual(Set(CoverSettings.keys.map(\.code)).count, 42)
        XCTAssertEqual(Set(CoverSettings.keys.map(\.symbol)).count, 42)
        value.flags = [.maskShift]
        XCTAssertFalse(value.isValid)
        value.key = CGKeyCode(kVK_ANSI_A)
        XCTAssertTrue(value.isValid)
        value.flags = []
        XCTAssertFalse(value.isValid)
        value.flags = [.maskControl, .maskAlphaShift]
        XCTAssertFalse(value.isValid)
        value.flags = [.maskCommand, .maskAlternate]
        value.key = .max
        XCTAssertFalse(value.isValid)
        value.key = nil
        XCTAssertTrue(value.isValid)
        for seconds in [2, 3, 30, 31] {
            value.holdSeconds = seconds
            XCTAssertEqual(value.isValid, seconds == 3 || seconds == 30)
        }
        value.holdSeconds = 7
        for minutes in [0, 1, 1440, 1441] {
            value.idleMinutes = minutes
            XCTAssertEqual(value.isValid, minutes == 1 || minutes == 1440)
        }
    }

    func testCoverSettingsPersistAndInvalidDataFallsBack() throws {
        let suite = "test.cover." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(CoverSettings.load(from: defaults), CoverSettings())
        var value = CoverSettings()
        value.idleMinutes = 12
        value.holdSeconds = 6
        value.flags = [.maskCommand]
        value.key = CGKeyCode(kVK_ANSI_0)
        value.save(to: defaults)
        let saved = CoverSettings.load(from: defaults)
        XCTAssertEqual(saved, value)
        value.idleMinutes = -1
        value.save(to: defaults)
        XCTAssertEqual(CoverSettings.load(from: defaults), saved)
        defaults.set(try JSONEncoder().encode(value), forKey: "coverSettings")
        XCTAssertEqual(CoverSettings.load(from: defaults), CoverSettings())
        defaults.set(Data([1, 2]), forKey: "coverSettings")
        XCTAssertEqual(CoverSettings.load(from: defaults), CoverSettings())
    }

    @MainActor func testConfiguredMenuLabelsAndIdleDeadline() async {
        let language = Localization.shared
        let previous = language.choice
        defer { language.select(previous, defaults: nil) }
        var value = CoverSettings()
        value.idleMinutes = 17
        value.holdSeconds = 11
        value.flags = [.maskControl, .maskAlternate]
        value.key = CGKeyCode(kVK_ANSI_K)
        for choice in LanguageChoice.supported {
            language.select(choice, defaults: nil)
            XCTAssertTrue(value.rescueLabel.contains("⌃⌥K"))
            XCTAssertTrue(value.rescueLabel.contains("11"))
            XCTAssertTrue(value.idleLabel.contains("17"))
        }
        XCTAssertEqual(value.idleInterval, 1020)
        XCTAssertEqual(AppDelegate.nextIdleCheck(idle: 300, ready: true, idleInterval: value.idleInterval), 720)
        XCTAssertEqual(AppDelegate.nextIdleCheck(idle: 1020, ready: false, idleInterval: value.idleInterval), 10)
        XCTAssertNil(AppDelegate.nextIdleCheck(idle: 1020, ready: true, idleInterval: value.idleInterval))
        value.idleMinutes = 1
        XCTAssertNil(AppDelegate.nextIdleCheck(idle: 60, ready: true, idleInterval: value.idleInterval))
    }

    func testEntryRequiresReturnAndResetsOnInterruption() {
        var code = UnlockCode(credential: .trial(Data("123456".utf8)))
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
        var code = UnlockCode(credential: .trial(Data("123456".utf8)))
        XCTAssertEqual(code.keyDown(Int64(kVK_Return), now: 0), .typing(0))
        for key in [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_7] {
            _ = code.keyDown(Int64(key), now: 1)
        }
        XCTAssertEqual(code.keyDown(Int64(kVK_Delete), now: 1), .typing(5))
        XCTAssertEqual(code.keyDown(Int64(kVK_ANSI_Keypad6), now: 1), .typing(6))
        XCTAssertEqual(code.keyDown(Int64(kVK_ANSI_KeypadEnter), now: 1), .unlocked)
    }

    func testPasswordAttemptsAreThrottled() {
        var code = UnlockCode(credential: .trial(Data("123456".utf8)))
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

    func testPasswordLengthAndCharacterSet() {
        for password in ["1234", "123456", "123456789012", "abCD", "#$!%", " xY ", "aZ-9_+@1!bcDeFgH2*"] {
            XCTAssertTrue(UnlockCode.isValid(Data(password.utf8)))
        }
        for password in ["", "123", "aZ-9_+@1!bcDeFgH2*?", "abc\n", "123\t", "ABC\u{7f}", "ab中", "ab＠1", "abcd🙂"] {
            XCTAssertFalse(UnlockCode.isValid(Data(password.utf8)))
        }
        XCTAssertFalse(UnlockCode.isValid(Data([65, 66, 67, 255])))
    }

    func testEveryAllowedCharacterCanBeTypedWithoutAnInputMethod() {
        var reachable = Set<UInt8>()
        for key in Int64(0)...127 {
            for flags: CGEventFlags in [[], .maskShift] {
                if let value = UnlockCode.character(for: key, flags: flags) { reachable.insert(value) }
            }
        }
        XCTAssertEqual(reachable, Set(UInt8(0x20)...UInt8(0x7e)))
        for byte in UInt8.min...UInt8.max {
            XCTAssertEqual(UnlockCode.isValid(Data(repeating: byte, count: 4)), reachable.contains(byte))
        }
    }

    func testCaseAndShiftedSymbolsAreSignificant() {
        var code = UnlockCode(credential: .trial(Data("A@a!".utf8)))
        for flags: CGEventFlags in [[], .maskShift, .maskAlphaShift] {
            _ = code.keyDown(Int64(kVK_Return), now: 0)
            _ = code.keyDown(Int64(kVK_ANSI_A), flags: flags, now: 1)
            _ = code.keyDown(Int64(kVK_ANSI_2), flags: [.maskShift, .maskAlphaShift], now: 1)
            _ = code.keyDown(Int64(kVK_ANSI_A), flags: [.maskShift, .maskAlphaShift], now: 1)
            _ = code.keyDown(Int64(kVK_ANSI_1), flags: .maskShift, now: 1)
            let result = code.keyDown(Int64(kVK_Return), now: 2)
            XCTAssertEqual(result, flags.isEmpty ? .incorrect : .unlocked)
            code.cancelEntry()
        }
    }
}
