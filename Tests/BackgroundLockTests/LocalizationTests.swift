import Foundation
import XCTest
@testable import BackgroundLock

final class LocalizationTests: XCTestCase {
    func testLanguageOrderAndFallback() {
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["zh-Hans-CN", "en"]), .chinese)
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["en-GB", "zh"]), .english)
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["fr", "zh-Hant"]), .chinese)
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["de-DE"]), .english)
        XCTAssertEqual(LanguageChoice.english.resolve(preferred: ["zh"]), .english)
    }

    @MainActor func testPersistedChoiceAndSystemReset() async throws {
        let name = "local.backgroundlock.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let initial = Localization(defaults: defaults, preferred: ["zh-CN"])
        XCTAssertEqual(initial.text("cover.start"), "立即遮屏")
        initial.select(.english, defaults: defaults)
        let reopened = Localization(defaults: defaults, preferred: ["zh-CN"])
        XCTAssertEqual(reopened.text("cover.start"), "Cover Now")
        reopened.select(.system, defaults: defaults)
        XCTAssertEqual(reopened.text("cover.start"), "立即遮屏")
    }

    @MainActor func testEnglishPromptsAndCustomBreakTextSurviveSwitch() async {
        let language = Localization.shared
        let previous = language.choice
        defer { language.select(previous, defaults: nil) }
        language.select(.english, defaults: nil)
        func prompt(_ feedback: UnlockCode.Feedback, trial: Int? = nil, secure: Bool = false) -> String {
            CurtainPrompt(feedback: feedback, secureInput: secure, trialSeconds: trial).message
        }
        XCTAssertTrue(prompt(.typing(2)).contains("app PIN"))
        XCTAssertTrue(prompt(.typing(2), trial: 5).contains("trial code"))
        XCTAssertTrue(prompt(.typing(2), secure: true).contains("Do not enter"))
        XCTAssertEqual(prompt(.wait(10)), "Try again in 10 s")
        XCTAssertEqual(tr("eye.schedule", 20, "20 s", 5), "Work 20 min · Rest 20 s · Repeat every 5 min at 100%")
        XCTAssertEqual(tr("eye.remaining", "15 min"), "15 min until 100%")
        XCTAssertEqual(EyeTime.short(3900), "1 hr 5 min")
        var rules = EyeRules()
        XCTAssertTrue(rules.reminder.contains("distance"))
        rules.message = "喝水 / Water"
        language.select(.chinese, defaults: nil)
        XCTAssertEqual(rules.reminder, "喝水 / Water")
        XCTAssertEqual(EyeRules().reminder, "放松一下，看看远处")
        XCTAssertEqual(EyeTime.short(3900), "1 时 5 分")
    }

    @MainActor func testStringTablesAndFormatArgumentsMatch() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/BackgroundLock/Resources")
        let appPath = ProcessInfo.processInfo.environment["BACKGROUNDLOCK_APP"]
        let bundle = try appPath.map { try XCTUnwrap(Bundle(path: $0)) } ?? Bundle.main
        if appPath != nil { XCTAssertEqual(bundle.bundleIdentifier, "local.backgroundlock") }
        let language = Localization(bundle: bundle)
        func load(_ name: String) throws -> [String: String] {
            let url = root.appendingPathComponent("\(name).lproj/Localizable.strings")
            let data = try Data(contentsOf: url)
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        }
        func placeholders(_ text: String) -> [String] {
            // An escaped percent sign is display text, not a format argument.
            text.replacingOccurrences(of: "%%", with: "")
                .matches(of: #/%(?:ld|@)/#).map { String($0.output) }
        }
        let zh = try load("zh-Hans")
        let en = try load("en")
        XCTAssertEqual(Set(zh.keys), Set(en.keys))
        for (key, chinese) in zh {
            let english = try XCTUnwrap(en[key])
            XCTAssertEqual(placeholders(chinese), placeholders(english), key)
            XCTAssertFalse(english.isEmpty || chinese.isEmpty)
            XCTAssertNil(english.range(of: #"\p{Han}"#, options: .regularExpression), key)
            language.select(.english, defaults: nil)
            XCTAssertEqual(language.text(key), english, key)
            language.select(.chinese, defaults: nil)
            XCTAssertEqual(language.text(key), chinese, key)
        }
    }
}
