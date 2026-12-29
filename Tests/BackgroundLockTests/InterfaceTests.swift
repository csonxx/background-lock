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

    @MainActor func testUnlockFieldOnlyAppearsWhileAcceptingInput() async {
        let language = Localization.shared
        let previous = language.choice
        defer { language.select(previous, defaults: nil) }
        for choice in LanguageChoice.supported {
            language.select(choice, defaults: nil)
            for trial: Int? in [nil, 20] {
                func prompt(_ feedback: UnlockCode.Feedback, secure: Bool = false) -> CurtainPrompt {
                    CurtainPrompt(feedback: feedback, secureInput: secure, trialSeconds: trial)
                }
                let idle = prompt(.idle)
                XCTAssertFalse(idle.showsEntry)
                XCTAssertEqual(idle.hint, tr(trial == nil ? "unlock.ready" : "unlock.readyTrial"))
                XCTAssertTrue(prompt(.typing(0)).showsEntry)
                XCTAssertEqual(prompt(.typing(0)).dots, "")
                XCTAssertEqual(prompt(.typing(18)).dots.count, 18)
                XCTAssertTrue(prompt(.tooLong).showsEntry)
                XCTAssertNil(prompt(.tooLong).hint)
                XCTAssertTrue(prompt(.incorrect).showsEntry)
                XCTAssertEqual(prompt(.incorrect).message, tr(trial == nil ? "unlock.retry" : "unlock.retryTrial"))
                for state in [UnlockCode.Feedback.wait(30), .releasing, .verifying] {
                    XCTAssertFalse(prompt(state).showsEntry)
                    XCTAssertNil(prompt(state).hint)
                }
                let secure = prompt(.typing(10), secure: true)
                XCTAssertFalse(secure.showsEntry)
                XCTAssertNil(secure.hint)
                XCTAssertEqual(secure.dots, "")
            }
        }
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
        var passwordClicks = [PasswordStatus]()
        let window = ControlPanel(state: state, artwork: artwork) { action in
            switch action {
            case .password: passwordClicks.append(state.passwordStatus)
            case .settings(let settings): state.settings = settings
            default: XCTFail("Unexpected cover action")
            }
        }.makeWindow()
        let content = try XCTUnwrap(window.contentView)

        // Send clicks to the view under the pointer. Hidden windows discard sendEvent.
        // The mouse-up stays in this test process, including during button tracking.
        func click(_ top: CGFloat, x: CGFloat = 92) async throws {
            try await Task.sleep(for: .milliseconds(120))
            content.layoutSubtreeIfNeeded()
            let point = NSPoint(x: x, y: content.bounds.height - top)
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

        // The new toggle has its own hit target between auto-cover and compatibility.
        XCTAssertFalse(state.settings.dimming.enabled)
        try await click(533, x: 979)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(state.settings.dimming.enabled)
        try await click(533, x: 979)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(state.settings.dimming.enabled)
        XCTAssertFalse(state.idle)
        XCTAssertFalse(state.compatibility)

        // Exercise the same row before and after setup without presenting a real dialog.
        for status in [PasswordStatus.missing, .configured, .unavailable] {
            state.recordPasswordStatus(status)
            try await click(447, x: 550)
        }
        XCTAssertEqual(passwordClicks, [.missing, .configured, .unavailable])
        passwordClicks.removeAll()
        state.recordPasswordStatus(.configured)
        for language in LanguageChoice.supported {
            Localization.shared.select(language, defaults: nil)
            // Fixed sidebar row centers. Use the same hit targets in all languages.
            let centers: [CGFloat] = [183, 232, 281]
            for black in [false, true] {
                state.black = black
                for (top, page) in zip(centers, [EyeMonitor.Page.today, .history, .rules]) {
                    let context = "\(language) black=\(black) destination=\(page)"
                    try await click(top)
                    XCTAssertEqual(state.eye.page, page, context)
                    // Change the plan in one page, then change it back from the other.
                    if language == .chinese && !black {
                        if page == .today {
                            try await click(621, x: 810)
                            XCTAssertEqual(state.eye.rules.mode, .fixed)
                        } else if page == .rules {
                            XCTAssertEqual(state.eye.rules.mode, .fixed)
                            try await click(381, x: 294)
                            XCTAssertEqual(state.eye.rules.mode, .smart)
                        }
                    }
                    try await click(134)
                    XCTAssertEqual(state.eye.page, .cover, context)
                }
            }
        }
        XCTAssertTrue(passwordClicks.isEmpty, "A navigation click reached a password control")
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
        for language in LanguageChoice.supported.reversed() {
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
        state.recordPasswordStatus(.missing)
        let panel = ControlPanel(state: state, artwork: artwork) { _ in XCTFail("Unexpected control action") }
        let window = panel.makeWindow()
        let content = try XCTUnwrap(window.contentView)
        XCTAssertEqual(content.bounds.size, NSSize(width: 1040, height: 680))
        // Replacing an NSHostingView can reset the window's size constraints.
        // Capture the real panel's limits before installing any preview views.
        let compact = window.contentMinSize
        let wide = window.contentMaxSize
        XCTAssertEqual(compact, NSSize(width: 984, height: 620))
        XCTAssertEqual(wide, NSSize(width: 1260, height: 850))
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
            let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds),
                                    "\(name) \(content.bounds.size)")
            content.cacheDisplay(in: content.bounds, to: rep)
            try save(rep.representation(using: .png, properties: [:]), name)
        }
        try capture("ControlPanel", content: content)
        let checkSizes = language == .russian || language == .chinese
        let standard = content.bounds.size
        func resized(_ size: NSSize, _ name: String, _ host: NSView) async throws {
            window.setContentSize(size)
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(160))
            XCTAssertEqual(host.bounds.size, size)
            try capture(name, content: host)
            window.setContentSize(standard)
        }
        if checkSizes {
            try await resized(compact, "CompactCover", content)
        }
        var settings = CoverSettings()
        if language == .english {
            settings.flags = [.maskControl, .maskShift]
            settings.key = 40 // K
            settings.holdSeconds = 6
            settings.idleMinutes = 12
        }
        for kind in [CoverSettingsEditor.Kind.rescue, .idle, .dim] {
            let editor = CoverSettingsEditor(kind: kind, settings: settings, showExternalHint: kind == .dim) { _ in
                XCTFail("Preview must not save settings")
            }
            let host = NSHostingView(rootView: editor.background(Veil.background))
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                styleMask: [.borderless], backing: .buffered, defer: false)
            panel.contentView = host
            try capture(kind == .rescue ? "RescueSettings" : kind == .dim ? "DimSettings" : "IdleSettings", content: host)
            XCTAssertFalse(panel.isVisible)
        }
        // Switch languages while the original hosting view is still attached.
        if language == .chinese {
            Localization.shared.select(.english, defaults: nil)
            try await Task.sleep(for: .milliseconds(250))
            try capture("SwitchedToEnglish", content: content)
            let before = try Data(contentsOf: directory.appendingPathComponent("ControlPanel.png"))
            let after = try Data(contentsOf: directory.appendingPathComponent("SwitchedToEnglish.png"))
            XCTAssertNotEqual(before, after)
            Localization.shared.select(language, defaults: nil)
            try await Task.sleep(for: .milliseconds(250))
            try capture("SwitchedToChinese", content: content)
        }
        state.settings.dimming.enabled = true
        state.recordPasswordStatus(.configured)
        try await Task.sleep(for: .milliseconds(150))
        try capture("PasswordSet", content: content)
        try await resized(compact, "CompactPasswordSet", content)
        state.recordPasswordStatus(.legacy)
        try await Task.sleep(for: .milliseconds(100))
        try capture("PasswordMigration", content: content)
        state.recordPasswordStatus(.unavailable)
        try await Task.sleep(for: .milliseconds(150))
        try capture("PasswordUnavailable", content: content)
        state.recordPasswordStatus(.configured)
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
            if checkSizes {
                try await resized(compact, "Compact" + name, dashboard)
                if page == .today { try await resized(wide, "Wide" + name, dashboard) }
            }
        }
        var fixedRules = rules
        fixedRules.mode = .fixed
        var fixedEngine = EyeEngine(now: start)
        _ = fixedEngine.advance(to: start.addingTimeInterval(1680), active: false, away: false,
                                available: true, rules: fixedRules)
        let fixed = EyeMonitor(engine: fixedEngine, readDate: { fixedEngine.clock.date })
        fixed.rules = fixedRules
        let fixedPanel = ControlPanel(state: ControlState(eye: fixed), artwork: artwork) { _ in
            XCTFail("Unexpected fixed timer preview action")
        }
        dashboard.rootView = fixedPanel
        for (name, page) in [("FixedTimer", EyeMonitor.Page.today), ("FixedSettings", .rules)] {
            fixed.page = page
            try await Task.sleep(for: .milliseconds(200))
            try capture(name, content: dashboard)
            if checkSizes { try await resized(compact, "Compact" + name, dashboard) }
        }
        let restStart = Date()
        let rest = EyeBreak(start: restStart, end: restStart.addingTimeInterval(300), style: .mini, challenge: 31)
        let reminder = NSHostingView(rootView: EyeRestView(session: rest, rules: rules,
                                    usage: example.day.usage, image: artwork.landscape, snooze: {}, skip: { _ in XCTFail() }))
        reminder.sizingOptions = []
        reminder.safeAreaRegions = []
        window.contentView = reminder
        window.contentMinSize = .zero
        window.setContentSize(EyeRestView.miniSize)
        XCTAssertEqual(reminder.bounds.size, EyeRestView.miniSize)
        try capture("EyeRest", content: reminder)
        XCTAssertFalse(window.isVisible)

        for hasCopy in [false, true] {
            let installed = hasCopy ? URL(fileURLWithPath: "/Applications/Moonveil.app") : nil
            let location = URL(fileURLWithPath: "/private/var/folders/test/T/AppTranslocation/12345678-1234-1234-1234-123456789000/d/Moonveil.app")
            let help = UpdateLocationHelp(translocated: true, running: location, installed: installed)
                .frame(width: 352, alignment: .leading).padding(18).background(Veil.surface)
                .environment(\.locale, Localization.shared.locale).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: help)
            let size = host.fittingSize
            XCTAssertEqual(size.width, 388, accuracy: 1)
            XCTAssertLessThan(size.height, 420)
            let popup = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                 styleMask: .borderless, backing: .buffered, defer: false)
            popup.contentView = host
            try capture(hasCopy ? "UpdateInstalled" : "UpdateMove", content: host)
            XCTAssertFalse(popup.isVisible)
        }

        let dialogs: [(String, SetupDialog.Purpose)] = [
            ("Password", .password(tr("pin.cover"))), ("ChangePassword", .changePassword),
            ("TrialCode", .trial("123456"))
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
            ("Curtain", 1470, 956, .idle, false, nil),
            ("Entry", 1280, 800, .typing(0), false, nil),
            ("Retry", 800, 600, .incorrect, false, nil),
            ("BlackEntry", 1024, 640, .typing(4), false, nil),
            ("PasswordMax", 320, 640, .typing(18), false, nil), ("Trial", 1920, 1080, .typing(4), false, 18),
            ("Warning", 390, 740, .typing(4), true, 18), ("TooLong", 390, 740, .tooLong, false, nil),
            ("Release", 800, 600, .releasing, false, nil)
        ]
        for (name, width, height, feedback, secure, trial) in scenes {
            let prompt = CurtainPrompt(feedback: feedback, secureInput: secure, trialSeconds: trial)
            let scene = CurtainContent(artwork: artwork, black: name == "BlackEntry", date: Date(), prompt: prompt)
            let renderer = ImageRenderer(content: scene.frame(width: CGFloat(width), height: CGFloat(height)))
            let cgImage = try XCTUnwrap(renderer.cgImage)
            XCTAssertEqual(cgImage.width, width)
            XCTAssertEqual(cgImage.height, height)
            let rep = NSBitmapImageRep(cgImage: cgImage)
            try save(rep.representation(using: .png, properties: [:]), name)
        }
    }
}
