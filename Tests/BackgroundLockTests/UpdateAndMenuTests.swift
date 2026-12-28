import AppKit
import Sparkle
import XCTest
@testable import BackgroundLock

final class UpdateAndMenuTests: XCTestCase {
    func testUpdatePolicyAndSettings() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Info.plist"))
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(info["SUScheduledCheckInterval"] as? Int, 3600)
        for key in ["SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction",
                    "SUEnableAutomaticChecks", "SUAutomaticallyUpdate"] {
            XCTAssertEqual(info[key] as? Bool, true, key)
        }
        XCTAssertNil(info["SUPublicEDKey"])
        XCTAssertEqual(info["SUFeedURL"] as? String,
                       "https://github.com/csonxx/background-lock/releases/latest/download/appcast.xml")
        for mode in UpdateMode.allCases {
            XCTAssertEqual(UpdateMode(checks: mode.checks, downloads: mode.downloads), mode)
        }
        XCTAssertEqual(UpdateMode(checks: false, downloads: true), .manual)
    }

    func testUpdateLocationUsesTheRunningVolumeInsteadOfTheFolderName() {
        let installed = URL(fileURLWithPath: "/Applications/Moonveil.app")
        let temporary = URL(fileURLWithPath: "/private/var/folders/a/AppTranslocation/UUID/d/Moonveil.app")
        let downloads = URL(fileURLWithPath: "/Users/example/Downloads/Moonveil.app")
        XCTAssertEqual(UpdateFailure.location(temporary, readOnly: true), .translocated)
        XCTAssertEqual(UpdateFailure.location(installed, readOnly: true), .readOnly)
        for url in [installed, temporary, downloads] {
            XCTAssertNil(UpdateFailure.location(url, readOnly: false))
        }
        XCTAssertNil(UpdateFailure.preflight(FileManager.default.temporaryDirectory))
        XCTAssertTrue(UpdateFailure.translocated.requiresRelaunch)
        XCTAssertTrue(UpdateFailure.readOnly.requiresRelaunch)
    }

    func testUpdateFailuresDistinguishLocationFromCancellationAndNetwork() {
        func classify(_ code: SUError) -> UpdateFailure? {
            UpdateFailure.classify(NSError(domain: SUSparkleErrorDomain, code: Int(code.rawValue)))
        }
        XCTAssertEqual(classify(.runningTranslocated), .translocated)
        XCTAssertEqual(classify(.runningFromDiskImageError), .readOnly)
        XCTAssertNil(classify(.noUpdateError))
        XCTAssertNil(classify(.installationCanceledError))
        XCTAssertNil(classify(.installationAuthorizeLaterError))
        XCTAssertNil(UpdateFailure.classify(nil))
        XCTAssertNil(UpdateFailure.classify(CocoaError(.userCancelled) as NSError))
        XCTAssertNil(UpdateFailure.classify(URLError(.cancelled) as NSError))
        let code = Int(SUError.runningTranslocated.rawValue)
        let problem = UpdateFailure.classify(NSError(domain: NSURLErrorDomain, code: code))
        XCTAssertEqual(problem, .other(domain: NSURLErrorDomain, code: code))
        XCTAssertEqual(problem?.requiresRelaunch, false)
        XCTAssertEqual(classify(.signatureError), .other(domain: SUSparkleErrorDomain,
                                                        code: Int(SUError.signatureError.rawValue)))
    }

    func testRevealOnlyOffersAnExistingMoonveilBundle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func copy(_ group: String, id: String) throws -> URL {
            let dir = root.appendingPathComponent(group, isDirectory: true)
            let contents = dir.appendingPathComponent("Moonveil.app/Contents", isDirectory: true)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL",
                        "CFBundleExecutable": "Moonveil", "CFBundleVersion": "15"]
            try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
            return dir
        }
        let unrelated = try copy("wrong", id: "example.other")
        let installed = try copy("Applications", id: "local.backgroundlock")
        XCTAssertNil(UpdateFailure.installedCopy(in: [root, unrelated]))
        XCTAssertEqual(UpdateFailure.installedCopy(in: [unrelated, installed]),
                       installed.appendingPathComponent("Moonveil.app", isDirectory: true))
    }

    @MainActor func testSparkleReceivesUpdateSafetyCallbacks() async {
        let updates = AppUpdates()
        for selector in ["updater:mayPerformUpdateCheck:error:", "updater:shouldProceedWithUpdate:updateCheck:error:",
                         "updaterShouldRelaunchApplication:", "updater:willInstallUpdateOnQuit:immediateInstallationBlock:",
                         "updater:didFinishUpdateCycleForUpdateCheck:error:", "updaterDidNotFindUpdate:error:",
                         "standardUserDriverShouldHandleShowingScheduledUpdate:andInImmediateFocus:"] {
            XCTAssertTrue(updates.responds(to: NSSelectorFromString(selector)), selector)
        }
        XCTAssertFalse(updates.enabled)
    }

    @MainActor func testMenuActionsAndHiddenItems() async throws {
        _ = NSApplication.shared
        let lang = Localization.shared
        let previous = lang.choice
        defer { lang.select(previous, defaults: nil) }
        let app = AppDelegate()
        app.controls.eye.rules.enabled = true
        for choice in LanguageChoice.supported {
            lang.select(choice, defaults: nil)
            let menu = app.makeMenu(isLocked: false)
            let rest = try XCTUnwrap(menu.item(withTitle: tr("eye.rest"))?.submenu)
            let pause = try XCTUnwrap(menu.item(withTitle: tr("eye.pause"))?.submenu)
            XCTAssertEqual(rest.items.map(\.tag), [1, 3, 5, 10])
            XCTAssertEqual(pause.items.map(\.tag), [5, 10, 30, 60, 120, 300, 0])
            for item in rest.items + pause.items {
                XCTAssertTrue(app.responds(to: try XCTUnwrap(item.action)))
                XCTAssertTrue(item.target === app)
            }
            XCTAssertEqual(pause.items.last?.title, tr("eye.nextDay"))
            for key in ["trial.menu", "permissions.menu", "cover.softwareMenu"] {
                XCTAssertNil(menu.item(withTitle: tr(key)))
            }
            XCTAssertNil(menu.item(withTitle: app.controls.settings.rescueLabel))
            XCTAssertNotNil(menu.item(withTitle: tr("cover.start")))
            let updateItem = try XCTUnwrap(menu.item(withTitle: tr("update.check")))
            XCTAssertFalse(app.validateMenuItem(updateItem))
            for item in rest.items + pause.items { XCTAssertTrue(app.validateMenuItem(item)) }
            XCTAssertEqual(app.makeMenu(isLocked: true).items.map(\.title), [tr("unlock.menu")])
            if choice == .chinese {
                XCTAssertEqual(pause.items.map(\.title), ["5 分钟", "10 分钟", "30 分钟", "1 小时", "2 小时", "5 小时", "今天都不提醒"])
                pause.performActionForItem(at: 6)
                XCTAssertNotNil(app.controls.eye.engine.clock.pauseUntil)
                let paused = app.makeMenu(isLocked: false)
                let i = paused.indexOfItem(withTitle: tr("eye.resume"))
                XCTAssertGreaterThanOrEqual(i, 0)
                if i >= 0 { paused.performActionForItem(at: i) }
                XCTAssertNil(app.controls.eye.engine.clock.pauseUntil)
            }
        }
    }

    func testOneOffBreakDoesNotChangePlanOrResetEarly() throws {
        let date = Date(timeIntervalSince1970: 1_740_000_000)
        var rules = EyeRules()
        rules.enabled = true
        rules.restSeconds = 20
        for minutes in EyeQuickActions.breaks {
            var engine = EyeEngine(now: date)
            _ = engine.advance(to: date.addingTimeInterval(60), active: true, away: false, available: true, rules: rules)
            engine.start(rules, manual: true, minutes: minutes)
            let session = try XCTUnwrap(engine.currentBreak)
            XCTAssertEqual(session.duration, minutes * 60)
            _ = engine.advance(to: session.end.addingTimeInterval(-1), active: false, away: false, available: true, rules: rules)
            XCTAssertEqual(engine.accumulatedSeconds, 60)
            XCTAssertEqual(engine.advance(to: session.end, active: false, away: false, available: true, rules: rules), [.finished])
            XCTAssertEqual(engine.accumulatedSeconds, 0)
            engine.start(rules)
            XCTAssertEqual(engine.currentBreak?.duration, 20)
        }
    }

    func testPauseEndsAtLocalMidnightAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 0, minute: 15)))
        for minutes in EyeQuickActions.pauses {
            let deadline = EyeQuickActions.pauseDeadline(minutes: minutes, from: date, calendar: calendar)
            XCTAssertEqual(deadline.timeIntervalSince(date), Double(minutes == 0 ? 22 * 3600 + 45 * 60 : minutes * 60))
        }
    }
}
