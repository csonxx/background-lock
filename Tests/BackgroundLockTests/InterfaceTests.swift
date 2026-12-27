import SwiftUI
import XCTest
@testable import BackgroundLock

final class InterfaceTests: XCTestCase {
    func testClockPadsMinutesAndMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        for (seconds, expected) in [(0, "00:00"), (8 * 3600 + 60, "08:01"), (12 * 3600, "12:00"), (86399, "23:59")] {
            let date = Date(timeIntervalSince1970: Double(seconds))
            XCTAssertEqual(MoonlightClock.digits(for: date, in: calendar), expected)
        }
    }

    @MainActor func testSecureInputHidesDigitsEvenInTrial() async {
        let previous = Localization.shared.choice
        defer { Localization.shared.select(previous, defaults: nil) }
        Localization.shared.select(.chinese, defaults: nil)
        let prompt = CurtainPrompt(feedback: .typing(6), secureInput: true, trialSeconds: 12)
        XCTAssertTrue(prompt.warning)
        XCTAssertTrue(prompt.message.contains("请勿输入密码"))
        XCTAssertEqual(prompt.dots, "")
        XCTAssertEqual(prompt.trialSeconds, 12)
    }

    @MainActor func testUnlockPromptsDistinguishTrialAndPermanentCode() async {
        let previous = Localization.shared.choice
        defer { Localization.shared.select(previous, defaults: nil) }
        Localization.shared.select(.chinese, defaults: nil)
        let normal = CurtainPrompt(feedback: .typing(3), secureInput: false, trialSeconds: nil)
        let trial = CurtainPrompt(feedback: .typing(3), secureInput: false, trialSeconds: 30)
        XCTAssertTrue(normal.message.contains("应用密码"))
        XCTAssertTrue(trial.message.contains("试用码"))
        XCTAssertEqual(normal.dots, "•••")
        XCTAssertTrue(CurtainPrompt(feedback: .incorrect, secureInput: false, trialSeconds: nil).warning)
        XCTAssertEqual(CurtainPrompt(feedback: .wait(10), secureInput: false, trialSeconds: nil).message, "10 秒后重试")
    }

    @MainActor func testPermissionStateRequiresBothGrants() async {
        let previous = Localization.shared.choice
        defer { Localization.shared.select(previous, defaults: nil) }
        Localization.shared.select(.chinese, defaults: nil)
        let state = ControlState()
        XCTAssertEqual(state.permissionLabel, "待授权")
        state.accessibility = true
        XCTAssertEqual(state.permissionLabel, "部分授权")
        state.monitoring = true
        XCTAssertEqual(state.permissionLabel, "已授权")
        state.accessibility = false
        XCTAssertEqual(state.permissionLabel, "部分授权")
    }

    @MainActor func testClickNavigation() async throws {
        _ = NSApplication.shared
        let previous = Localization.shared.choice
        defer { Localization.shared.select(previous, defaults: nil) }
        let artwork = testArtwork()
        XCTAssertNotNil(artwork.landscape)
        let state = ControlState()
        let window = ControlPanel(state: state, artwork: artwork) { _ in
            XCTFail("A navigation click reached a cover control")
        }.makeWindow()
        let content = try XCTUnwrap(window.contentView)

        // Send clicks to the view under the pointer. Hidden windows discard sendEvent.
        // The mouse-up stays in this test process, including during button tracking.
        func click(_ x: CGFloat) async throws {
            try await Task.sleep(for: .milliseconds(120))
            content.layoutSubtreeIfNeeded()
            let point = NSPoint(x: x, y: content.bounds.height - 47)
            let hit = try XCTUnwrap(content.superview?.hitTest(point))
            let time = ProcessInfo.processInfo.systemUptime
            let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: time, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
                timestamp: time + 0.01, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
            NSApp.postEvent(up, atStart: true)
            hit.mouseDown(with: down)
            if let release = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) {
                hit.mouseUp(with: release)
            }
            await Task.yield()
            XCTAssertFalse(window.isVisible)
        }

        for language in LanguageChoice.supported {
            Localization.shared.select(language, defaults: nil)
            // Tab centers in the fixed 900 x 628 panel.
            let centers: [CGFloat] = [.chinese, .traditionalChinese].contains(language) ? [375, 467, 580] : [398, 510, 615]
            for black in [false, true] {
                state.black = black
                for (x, page) in zip(centers, [EyeMonitor.Page.today, .history, .rules]) {
                    let context = "\(language) black=\(black) destination=\(page)"
                    try await click(x)
                    XCTAssertEqual(state.eye.page, page, context)
                    try await click(290)
                    XCTAssertEqual(state.eye.page, .cover, context)
                }
            }
        }
    }

    @MainActor private func testArtwork() -> Artwork {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let assets = ProcessInfo.processInfo.environment["BACKGROUNDLOCK_ARTWORK"].map { URL(fileURLWithPath: $0) }
            ?? root.appendingPathComponent("Assets")
        return Artwork(directory: assets)
    }

    // Render in the XCTest process only. Never activate, order front, request permissions or install a tap.
    @MainActor func testOffscreenInterface() async throws {
        let previous = Localization.shared.choice
        defer { Localization.shared.select(previous, defaults: nil) }
        for language in LanguageChoice.supported {
            Localization.shared.select(language, defaults: nil)
            try await renderInterface(language)
        }
    }

    @MainActor private func renderInterface(_ language: LanguageChoice) async throws {
        _ = NSApplication.shared
        let paths = ProcessInfo.processInfo.environment
        let artwork = testArtwork()
        XCTAssertNotNil(artwork.icon)
        XCTAssertNotNil(artwork.portrait)
        XCTAssertNotNil(artwork.landscape)
        let state = ControlState()
        let panel = ControlPanel(state: state, artwork: artwork) { _ in XCTFail("Unexpected control action") }
        let window = panel.makeWindow()
        let content = try XCTUnwrap(window.contentView)
        XCTAssertEqual(content.bounds.size, NSSize(width: 900, height: 628))
        XCTAssertFalse(window.isVisible)
        guard let output = paths["BACKGROUNDLOCK_PREVIEWS"] else { return }
        let directory = URL(fileURLWithPath: output).appendingPathComponent(language.rawValue)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func save(_ data: Data?, _ name: String) throws {
            let png = try XCTUnwrap(data)
            try png.write(to: directory.appendingPathComponent(name + ".png"))
        }
        func capture(_ name: String, content: NSView) throws {
            content.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: rep)
            try save(rep.representation(using: .png, properties: [:]), name)
        }
        try capture("ControlPanel", content: content)
        // Switch languages while the original hosting view is still attached.
        if language == .chinese {
            Localization.shared.select(.english, defaults: nil)
            try await Task.sleep(for: .milliseconds(250))
            try capture("SwitchedToEnglish", content: content)
            let before = try Data(contentsOf: directory.appendingPathComponent("ControlPanel.png"))
            let after = try Data(contentsOf: directory.appendingPathComponent("SwitchedToEnglish.png"))
            XCTAssertNotEqual(before, after)
            Localization.shared.select(language, defaults: nil)
        }
        state.accessibility = true
        state.monitoring = true
        state.compatibility = true
        state.rescue = false
        state.idle = true
        state.black = true
        state.trialResult = tr("trial.last", tr("trial.expired"))
        // Let SwiftUI observe the model and settle the native switch animations.
        try await Task.sleep(for: .milliseconds(350))
        try capture("ControlPanelBlack", content: content)
        let normal = try Data(contentsOf: directory.appendingPathComponent("ControlPanel.png"))
        let black = try Data(contentsOf: directory.appendingPathComponent("ControlPanelBlack.png"))
        XCTAssertNotEqual(normal, black)
        XCTAssertFalse(window.isVisible)
        state.eye.page = .today
        try await Task.sleep(for: .milliseconds(200))
        try capture("EyeOff", content: content)
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(9 * 3600)
        var example = EyeEngine(now: start)
        var rules = EyeRules()
        rules.enabled = true
        for index in 1...470 {
            _ = example.advance(to: start.addingTimeInterval(Double(index * 60)),
                                active: !(156...219).contains(index), away: false, available: true, rules: rules)
            if index == 60 { example.snooze(rules) }
            if index == 130 { example.skip(rules) }
        }
        let eye = EyeMonitor(engine: example, readDate: { example.clock.date })
        var displayRules = rules
        displayRules.mode = .continuous
        eye.rules = displayRules
        let dashboard = NSHostingView(rootView: ControlPanel(state: ControlState(eye: eye), artwork: artwork) {
            _ in XCTFail("Unexpected control action")
        })
        dashboard.sizingOptions = []
        dashboard.safeAreaRegions = []
        window.contentView = dashboard
        let pages: [(String, EyeMonitor.Page)] = [("EyeToday", .today), ("EyeRules", .rules), ("EyeHistory", .history)]
        for (name, page) in pages {
            if page == .rules { eye.rules = rules }
            eye.page = page
            try await Task.sleep(for: .milliseconds(300))
            try capture(name, content: dashboard)
        }
        let restStart = Date()
        let rest = EyeBreak(start: restStart, end: restStart.addingTimeInterval(300), style: .mini, challenge: 31)
        let reminder = NSHostingView(rootView: EyeRestView(session: rest, rules: rules,
                                    usage: example.day.usage, image: artwork.landscape, snooze: {}, skip: { _ in XCTFail() }))
        reminder.sizingOptions = []
        reminder.safeAreaRegions = []
        window.contentView = reminder
        window.setContentSize(NSSize(width: 368, height: 260))
        try capture("EyeRest", content: reminder)
        XCTAssertFalse(window.isVisible)

        let dialogs: [(String, SetupDialog.Purpose)] = [
            ("Password", .password(tr("pin.cover"))), ("TrialCode", .trial("123456"))
        ]
        for (name, purpose) in dialogs {
            let dialog = SetupDialog(purpose: purpose) { _ in XCTFail("Unexpected modal action") }.makePanel()
            XCTAssertFalse(dialog.isVisible)
            let host = try XCTUnwrap(dialog.contentView)
            XCTAssertEqual(host.bounds.width, 392, accuracy: 1)
            XCTAssertGreaterThan(host.bounds.height, 180)
            try capture(name, content: host)
            XCTAssertFalse(dialog.isVisible)
        }
        let scenes: [(String, Int, Int, UnlockCode.Feedback, Bool, Int?)] = [
            ("Curtain", 1470, 956, .idle, false, nil), ("PasswordMax", 320, 640, .typing(18), false, nil), ("Trial", 1920, 1080, .typing(4), false, 18),
            ("Warning", 390, 740, .typing(4), true, 18), ("TooLong", 390, 740, .tooLong, false, nil),
            ("Release", 800, 600, .releasing, false, nil)
        ]
        for (name, width, height, feedback, secure, trial) in scenes {
            let prompt = CurtainPrompt(feedback: feedback, secureInput: secure, trialSeconds: trial)
            let scene = CurtainContent(artwork: artwork, black: false, date: Date(), prompt: prompt)
            let renderer = ImageRenderer(content: scene.frame(width: CGFloat(width), height: CGFloat(height)))
            let cgImage = try XCTUnwrap(renderer.cgImage)
            XCTAssertEqual(cgImage.width, width)
            XCTAssertEqual(cgImage.height, height)
            let rep = NSBitmapImageRep(cgImage: cgImage)
            try save(rep.representation(using: .png, properties: [:]), name)
        }
    }
}
