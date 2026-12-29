import Carbon.HIToolbox
import CoreGraphics
import XCTest
@testable import BackgroundLock

/// Construct Quartz events in memory. No event tap is installed and nothing is posted.
@MainActor
final class InputFilterTests: XCTestCase {
    private let codex: Int64 = 1234
    private let other: Int64 = 5678

    private func makeInput(trial: Bool = true, compatible: Bool = false) -> LocalInputLock {
        let policy = LocalInputLock.InputPolicy(allowOtherSoftware: compatible, codexPIDs: [codex])
        let code = Data("123456".utf8)
        let credential: UnlockCredential = trial ? .trial(code) : .saved(try! PasswordVerifier(password: code))
        return LocalInputLock(credential: credential, policy: policy) { _ in }
    }

    private func keyboard(_ key: Int, from pid: Int64 = 0) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true))
        event.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
        event.flags = []
        return event
    }

    func testMixedLocalAndAutomationEventsWhileEnteringCode() async throws {
        let input = makeInput()
        let enter = try keyboard(kVK_Return)
        let click = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                          mouseCursorPosition: .zero, mouseButton: .left))
        XCTAssertEqual(input.filter(.keyDown, enter, secureInput: false), .update(.typing(0)))
        for (index, key) in [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6].enumerated() {
            click.setIntegerValueField(.eventSourceUnixProcessID, value: codex)
            XCTAssertEqual(input.filter(.leftMouseDown, click, secureInput: false), .pass)
            click.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
            XCTAssertEqual(input.filter(.leftMouseDown, click, secureInput: false), .block)
            XCTAssertEqual(input.filter(.keyDown, try keyboard(kVK_ANSI_0, from: codex), secureInput: false), .pass)
            XCTAssertEqual(input.filter(.keyDown, try keyboard(kVK_Return, from: other), secureInput: false), .block)
            XCTAssertEqual(input.filter(.keyDown, try keyboard(key), secureInput: false), .update(.typing(index + 1)))
            XCTAssertEqual(input.filter(.keyUp, try keyboard(key), secureInput: false), .block)
        }
        XCTAssertEqual(input.filter(.keyDown, try keyboard(kVK_Return, from: codex), secureInput: false), .pass)
        XCTAssertEqual(input.filter(.keyDown, enter, secureInput: false), .update(.releasing))
        XCTAssertEqual(input.filter(.keyUp, enter, secureInput: false), .update(.unlocked))
        XCTAssertEqual(input.trialChecks?.keyboard, true)
    }

    func testMixedPasswordFromPhysicalKeysOnly() async throws {
        let policy = LocalInputLock.InputPolicy(allowOtherSoftware: false, codexPIDs: [codex])
        let input = LocalInputLock(credential: .trial(Data("aZ-9_+@1!bcDeFgH2*".utf8)), policy: policy) { _ in }
        let enter = try keyboard(kVK_Return)
        XCTAssertEqual(input.filter(.keyDown, enter, secureInput: false), .update(.typing(0)))
        let keys: [(Int, CGEventFlags)] = [
            (kVK_ANSI_A, []), (kVK_ANSI_Z, .maskShift), (kVK_ANSI_Minus, []), (kVK_ANSI_Keypad9, []),
            (kVK_ANSI_Minus, .maskShift), (kVK_ANSI_Equal, .maskShift), (kVK_ANSI_2, .maskShift),
            (kVK_ANSI_1, []), (kVK_ANSI_1, .maskShift), (kVK_ANSI_B, []), (kVK_ANSI_C, []),
            (kVK_ANSI_D, .maskAlphaShift), (kVK_ANSI_E, []), (kVK_ANSI_F, .maskShift),
            (kVK_ANSI_G, []), (kVK_ANSI_H, .maskShift), (kVK_ANSI_2, []), (kVK_ANSI_KeypadMultiply, [])
        ]
        for (index, pair) in keys.enumerated() {
            let event = try keyboard(pair.0)
            event.flags = pair.1
            XCTAssertEqual(input.filter(.keyDown, try keyboard(kVK_ANSI_A, from: codex), secureInput: false), .pass)
            XCTAssertEqual(input.filter(.keyDown, event, secureInput: false), .update(.typing(index + 1)))
        }
        XCTAssertEqual(input.filter(.keyDown, enter, secureInput: false), .update(.releasing))
        XCTAssertEqual(input.filter(.keyUp, enter, secureInput: false), .update(.unlocked))
    }

    private func submit(_ input: LocalInputLock, digit: Int) throws {
        let enter = try keyboard(kVK_Return)
        if input.feedback(secureInput: false) == .idle {
            XCTAssertEqual(input.filter(.keyDown, enter, secureInput: false), .update(.typing(0)))
        }
        for n in 1...4 {
            XCTAssertEqual(input.filter(.keyDown, try keyboard(digit), secureInput: false), .update(.typing(n)))
        }
        XCTAssertEqual(input.filter(.keyDown, enter, secureInput: false), .update(.releasing))
        XCTAssertEqual(input.filter(.keyUp, try keyboard(kVK_ANSI_KeypadEnter), secureInput: false), .block)
        XCTAssertEqual(input.filter(.keyUp, enter, secureInput: false), .update(.verifying))
        XCTAssertEqual(input.filter(.keyDown, enter, secureInput: false), .block)
        XCTAssertEqual(input.filter(.keyDown, try keyboard(kVK_ANSI_0, from: codex), secureInput: false), .pass)
    }

    func testSavedPasswordVerifiesOnReleaseAndThrottlesFailures() async throws {
        let verifier = try PasswordVerifier(password: Data("1111".utf8))
        for success in [true, false] {
            var results: [UnlockCode.Feedback] = []
            let input = LocalInputLock(credential: .saved(verifier),
                                       policy: .init(allowOtherSoftware: false, codexPIDs: [codex])) {
                results.append($0)
            }
            for n in 1...(success ? 2 : 5) {
                let correct = success && n == 2
                try submit(input, digit: correct ? kVK_ANSI_1 : kVK_ANSI_2)
                XCTAssertEqual(input.feedback(secureInput: false), .verifying)
                let deadline = ContinuousClock.now + .seconds(5)
                while results.count < n && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(10))
                }
                XCTAssertEqual(results.count, n)
                XCTAssertEqual(results.last, correct ? .unlocked : n == 5 ? .wait(30) : .incorrect)
            }
            if !success {
                guard case .wait = input.feedback(secureInput: false) else {
                    return XCTFail("Five incorrect attempts must start a cooldown")
                }
            }
        }
    }

    func testInterruptedVerificationCannotUnlock() async throws {
        let verifier = try PasswordVerifier(password: Data("1111".utf8))
        for cause in ["secure", "sleep", "tap", "stop"] {
            let input = LocalInputLock(credential: .saved(verifier),
                                       policy: .init(allowOtherSoftware: false, codexPIDs: [codex])) { _ in
                XCTFail("Late verification callback after \(cause)")
            }
            try submit(input, digit: kVK_ANSI_1)
            await Task.yield()
            switch cause {
            case "secure": _ = input.feedback(secureInput: true)
            case "sleep": input.interruptEntry()
            case "tap": _ = input.filter(.tapDisabledByTimeout, try keyboard(kVK_Return), secureInput: false)
            default: input.stop()
            }
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(input.feedback(secureInput: false), .idle)
        }
    }

    func testPartialOrListenOnlyTapDoesNotQualifyForCover() async {
        var info = CGEventTapInformation()
        info.tappingProcess = getpid()
        info.tapPoint = .cgSessionEventTap
        info.enabled = true
        info.eventsOfInterest = .max
        XCTAssertTrue(LocalInputLock.coversBasicInput(info))
        for type: CGEventType in [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseUp, .scrollWheel] {
            info.eventsOfInterest = CGEventMask.max ^ (1 << type.rawValue)
            XCTAssertFalse(LocalInputLock.coversBasicInput(info))
        }
        info.eventsOfInterest = .max
        info.options = .listenOnly
        XCTAssertFalse(LocalInputLock.coversBasicInput(info))
        info.options = .defaultTap
        info.enabled = false
        XCTAssertFalse(LocalInputLock.coversBasicInput(info))
        info.enabled = true
        info.processBeingTapped = 1234
        XCTAssertFalse(LocalInputLock.coversBasicInput(info))
    }

    func testOnlyBlockedLocalEventsCountInTrial() async throws {
        let input = makeInput()
        let event = try XCTUnwrap(CGEvent(source: nil))
        for type: CGEventType in [.mouseMoved, .leftMouseDown, .otherMouseDragged, .scrollWheel, .flagsChanged] {
            event.setIntegerValueField(.eventSourceUnixProcessID, value: codex)
            XCTAssertEqual(input.filter(type, event, secureInput: false), .pass)
            for source in [other, -1] {
                event.setIntegerValueField(.eventSourceUnixProcessID, value: source)
                XCTAssertEqual(input.filter(type, event, secureInput: false), .block)
            }
        }
        XCTAssertEqual(input.trialChecks?.click, false)
        XCTAssertEqual(input.trialChecks?.scroll, false)
        event.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        XCTAssertEqual(input.filter(.leftMouseDown, event, secureInput: false), .block)
        XCTAssertEqual(input.filter(.scrollWheel, event, secureInput: false), .block)
        XCTAssertEqual(input.trialChecks?.click, true)
        XCTAssertEqual(input.trialChecks?.scroll, true)
        XCTAssertEqual(input.trialChecks?.keyboard, false)

        let compatible = makeInput(trial: false, compatible: true)
        XCTAssertEqual(compatible.filter(.leftMouseDown, event, secureInput: false), .block)
        XCTAssertEqual(compatible.filter(.keyDown, try keyboard(kVK_Return, from: other), secureInput: false), .pass)
        XCTAssertEqual(compatible.feedback(secureInput: false), .idle)
        XCTAssertNil(compatible.trialChecks)
    }

    func testRepeatAndModifierShortcutsDoNotArmUnlock() async throws {
        let input = makeInput()
        let event = try keyboard(kVK_Return)
        event.flags = .maskCommand
        XCTAssertEqual(input.filter(.keyDown, event, secureInput: false), .block)
        event.flags = []
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        XCTAssertEqual(input.filter(.keyDown, event, secureInput: false), .block)
        XCTAssertEqual(input.feedback(secureInput: false), .idle)
    }

    func testSecureInputAndTapInterruptionDiscardPartialCode() async throws {
        for interruption: CGEventType in [.tapDisabledByTimeout, .tapDisabledByUserInput, .keyDown] {
            let input = makeInput()
            let enter = try keyboard(kVK_Return)
            let digit = try keyboard(kVK_ANSI_1)
            XCTAssertEqual(input.filter(.keyDown, enter, secureInput: false), .update(.typing(0)))
            XCTAssertEqual(input.filter(.keyDown, digit, secureInput: false), .update(.typing(1)))
            _ = input.filter(interruption, digit, secureInput: interruption == .keyDown)
            XCTAssertEqual(input.trialChecks?.interrupted, true)
            XCTAssertEqual(input.filter(.keyDown, digit, secureInput: false), .block)
            XCTAssertEqual(input.feedback(secureInput: false), .idle)
        }
    }
}
