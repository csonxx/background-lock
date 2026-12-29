import Carbon.HIToolbox
import CoreGraphics
import XCTest
@testable import BackgroundLock

final class SmartDimTests: XCTestCase {
    func testOldSettingsAndDimPersistence() throws {
        let name = "MoonveilTest-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var old = CoverSettings()
        old.idleMinutes = 71
        old.holdSeconds = 12
        old.save(to: defaults)
        let data = try XCTUnwrap(defaults.data(forKey: "coverSettings"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("smartDim"))
        var settings = CoverSettings.load(from: defaults)
        XCTAssertEqual(settings, old)
        XCTAssertNil(settings.dimming.interval)
        XCTAssertEqual(settings.dimming.seconds, 30)
        settings.dimming.enabled = true
        for n in [5, 17, 3600] {
            settings.dimming.seconds = n
            settings.save(to: defaults)
            XCTAssertEqual(CoverSettings.load(from: defaults), settings)
            XCTAssertEqual(settings.dimming.interval, Double(n))
        }
        for n in [-1, 0, 4, 3601] {
            settings.dimming.seconds = n
            XCTAssertFalse(settings.isValid)
            settings.save(to: defaults)
            XCTAssertEqual(CoverSettings.load(from: defaults).dimming.seconds, 3600)
        }
    }

    @MainActor private func input(_ delay: Double? = 5, compatible: Bool = false) -> LocalInputLock {
        LocalInputLock(credential: .trial(Data("1234".utf8)),
                       policy: .init(allowOtherSoftware: compatible, codexPIDs: [123]),
                       dimAfter: delay, now: 0) { _ in }
    }

    private func event(_ pid: Int64 = 0, key: Int = kVK_Return) throws -> CGEvent {
        let value = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: true))
        value.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
        value.flags = []
        return value
    }

    @MainActor func testAutonomousWorkAndMouseMovementNeverWakeTheCover() async throws {
        for compatible in [true, false] {
            let lock = input(compatible: compatible)
            let local = try event()
            let codex = try event(123)
            let other = try event(456)
            lock.updateDimming(now: 4.999)
            XCTAssertFalse(lock.dimmed)
            XCTAssertEqual(lock.filter(.keyDown, codex, secureInput: false, now: 4.999), .pass)
            lock.updateDimming(now: 5)
            XCTAssertTrue(lock.dimmed)
            for kind in [CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .scrollWheel, .mouseMoved] {
                XCTAssertEqual(lock.filter(kind, codex, secureInput: false, now: 7), .pass)
                XCTAssertEqual(lock.filter(kind, other, secureInput: false, now: 7), compatible ? .pass : .block)
            }
            for type in [CGEventType.mouseMoved, .scrollWheel, .keyUp, .leftMouseUp] {
                XCTAssertEqual(lock.filter(type, local, secureInput: false, now: 8), .block)
            }
            XCTAssertTrue(lock.dimmed)
            XCTAssertEqual(lock.filter(.keyDown, local, secureInput: false, now: 9), .update(.idle))
            XCTAssertFalse(lock.dimmed)
            local.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
            XCTAssertEqual(lock.filter(.keyDown, local, secureInput: false, now: 9), .block)
            XCTAssertEqual(lock.filter(.keyUp, local, secureInput: false, now: 9), .block)
            XCTAssertEqual(lock.filter(.keyDown, try event(key: kVK_ANSI_1), secureInput: false, now: 10), .block)
            XCTAssertEqual(lock.filter(.keyDown, try event(), secureInput: false, now: 11), .update(.typing(0)))
        }
    }

    @MainActor func testWakeConsumesClickAndClearsPartialPassword() async throws {
        for type in [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .flagsChanged] {
            let lock = input()
            _ = lock.filter(.keyDown, try event(), secureInput: false, now: 3)
            _ = lock.filter(.keyDown, try event(key: kVK_ANSI_1), secureInput: false, now: 4)
            lock.updateDimming(now: 8.9)
            XCTAssertFalse(lock.dimmed)
            lock.updateDimming(now: 9)
            XCTAssertTrue(lock.dimmed)
            XCTAssertEqual(lock.filter(type, try event(), secureInput: false, now: 10), .update(.idle))
            XCTAssertEqual(lock.filter(.keyDown, try event(), secureInput: false, now: 11), .update(.typing(0)))
            lock.updateDimming(now: 16)
            XCTAssertTrue(lock.dimmed)
            lock.resetDimming(now: 18)
            lock.updateDimming(now: 22)
            XCTAssertFalse(lock.dimmed)
        }
    }

    @MainActor func testOffAndPendingUnlockNeverDim() async throws {
        let disabled = input(nil)
        disabled.updateDimming(now: 86400)
        XCTAssertFalse(disabled.dimmed)
        let lock = input()
        for key in [kVK_Return,kVK_ANSI_1,kVK_ANSI_2,kVK_ANSI_3,kVK_ANSI_4,kVK_Return] {
            _ = lock.filter(.keyDown, try event(key: key), secureInput: false, now: 1)
        }
        lock.updateDimming(now: 8)
        XCTAssertFalse(lock.dimmed)
        XCTAssertEqual(lock.filter(.keyUp, try event(), secureInput: false, now: 9), .update(.unlocked))
    }

    func testExternalBrightnessProtocol() {
        var frame: [UInt8] = [0x6e,0x88,2,0,0x10,0,0,100,0,57]
        frame.append(frame.reduce(0x50,^))
        XCTAssertEqual(DDC.parse(frame), 57)
        frame[1] = 0x51
        XCTAssertEqual(DDC.parse(frame), 57)
        frame[9] = 66
        XCTAssertNil(DDC.parse(frame))
        XCTAssertNil(DDC.parse([]))
        for fields: [UInt8] in [[0x6e,0x88,2,0,0x10,0,0,100,0,101], [0x6e,0x88,2,1,0x10,0,0,100,0,1],
                               [0x6e,0x88,2,0,0x12,0,0,100,0,2]] {
            XCTAssertNil(DDC.parse(fields + [fields.reduce(0x50,^)]))
        }
    }

    func testRestoreEvenAfterCrashAndUnsupportedMonitor() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var levels: [String: Float] = ["internal": 0.56, "external-a": 41, "external-b": 75]
        let initial = levels
        let lights = levels.keys.map { id in
            Backlight(id: id, read: { levels[id] }, write: { levels[id] = $0; return true })
        } + [Backlight(id: "unsupported", read: { nil }, write: { _ in XCTFail("Blind write"); return false })]
        BacklightWorker.manage(lights, file: file, active: { true }) {
            XCTAssertEqual(levels, ["internal": 0.01, "external-a": 0, "external-b": 0])
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
        XCTAssertEqual(levels, initial)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try JSONEncoder().encode(initial).write(to: file)
        levels = levels.mapValues { _ in 0 }
        BacklightWorker.manage(lights, file: file, active: { false }) { XCTFail("Recovery should exit") }
        XCTAssertEqual(levels, initial)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testLateDDCReplyDoesNotDimAfterWake() {
        var active = true
        let light = Backlight(id: "external", read: { active = false; return 60 },
                              write: { _ in XCTFail("Late write"); return false })
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        BacklightWorker.manage([light], file: file, active: { active }) { XCTFail("Already awake") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testUnpluggedDisplayRestoresOnlyOnMatchingReconnect() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var connected = true
        var level: Float = 37
        let original = Backlight(id: "external-101", read: { connected ? level : nil }, write: {
            guard connected else { return false }
            level = $0
            return true
        })
        BacklightWorker.manage([original], file: file, active: { true }) {
            XCTAssertEqual(level, 0)
            connected = false
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let different = Backlight(id: "external-102", read: { 80 }, write: { _ in
            XCTFail("Must not restore on a different monitor")
            return false
        })
        BacklightWorker.manage([different], file: file, active: { false }) { XCTFail("Unexpected dim") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        connected = true
        BacklightWorker.manage([original], file: file, active: { false }) { XCTFail("Unexpected dim") }
        XCTAssertEqual(level, 37)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
