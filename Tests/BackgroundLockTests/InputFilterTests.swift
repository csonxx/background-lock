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
        return LocalInputLock(password: Data("123456".utf8), policy: policy, trial: trial) { _ in }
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
