import Foundation
import XCTest
@testable import BackgroundLock

final class LocalizationTests: XCTestCase {
    func testLanguageOrderAndFallback() {
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["zh-Hans-CN", "en"]), .chinese)
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["en-GB", "zh"]), .english)
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["fr", "zh-Hant"]), .traditionalChinese)
        for tag in ["zh-TW", "zh_HK", "zh-MO", "zh-Hant-CN"] {
            XCTAssertEqual(LanguageChoice.system.resolve(preferred: [tag]), .traditionalChinese, tag)
        }
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["zh-Hans-TW"]), .chinese)
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["ja-JP"]), .japanese)
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["th-TH"]), .thai)
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["ru-RU"]), .russian)
        XCTAssertEqual(LanguageChoice.system.resolve(preferred: ["de-DE"]), .english)
        XCTAssertEqual(LanguageChoice.english.resolve(preferred: ["zh"]), .english)
    }

    @MainActor func testPersistedChoiceAndSystemReset() async throws {
        let name = "local.backgroundlock.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let initial = Localization(defaults: defaults, preferred: ["zh-CN"])
        XCTAssertEqual(initial.choice, .english)
        XCTAssertEqual(initial.text("cover.start"), "Cover Now")
        for choice in LanguageChoice.supported {
            initial.select(choice, defaults: defaults)
            let restored = Localization(defaults: defaults, preferred: ["zh-CN"])
            XCTAssertEqual(restored.active, choice)
            XCTAssertEqual(restored.locale.identifier, choice.tag)
        }
        defaults.set("unknown", forKey: "interfaceLanguage")
        let reopened = Localization(defaults: defaults, preferred: ["zh-CN"])
        XCTAssertEqual(reopened.text("cover.start"), "Cover Now")
        reopened.select(.system, defaults: defaults)
        XCTAssertEqual(reopened.text("cover.start"), "立即遮屏")
        XCTAssertEqual(Localization(defaults: defaults, preferred: ["th-TH"]).active, .thai)
    }

    @MainActor func testEnglishPromptsAndCustomBreakTextSurviveSwitch() async {
        let language = Localization.shared
        let previous = language.choice
        defer { language.select(previous, defaults: nil) }
        language.select(.english, defaults: nil)
        func prompt(_ feedback: UnlockCode.Feedback, trial: Int? = nil, secure: Bool = false) -> String {
            CurtainPrompt(feedback: feedback, secureInput: secure, trialSeconds: trial).message
        }
        XCTAssertTrue(prompt(.typing(2)).contains("app password"))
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

    @MainActor func testChineseSwitchUpdatesPromptsAndPendingErrors() async {
        let language = Localization.shared
        let previous = language.choice
        defer { language.select(previous, defaults: nil) }
        language.select(.english, defaults: nil)
        let error = EyeMonitor.Issue(key: "error.skipped", count: 2)
        XCTAssertTrue(error.message.contains("Skipped"))
        for choice in [LanguageChoice.chinese, .traditionalChinese] {
            language.select(choice, defaults: nil)
            XCTAssertTrue(error.message.contains("2"))
            XCTAssertFalse(error.message.contains("Skipped"))
            let idle = CurtainPrompt(feedback: .idle, secureInput: false, trialSeconds: nil)
            XCTAssertTrue(idle.message.contains(choice == .chinese ? "回车键" : "傳回鍵"))
            XCTAssertTrue(idle.hint?.contains(choice == .chinese ? "输入框" : "輸入框") == true)
            for text in [tr("help.unlock"), tr("trial.help"), tr("unlock.long"), tr("pin.saved"),
                         tr("unlock.confirm"), tr("error.keychain", -1), tr("pin.guide"), tr("pin.placeholder")] {
                XCTAssertNil(text.range(of: "[A-Za-z]", options: .regularExpression), text)
            }
        }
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
        let tags = ["en", "ja", "th", "zh-Hans", "zh-Hant", "ru"]
        XCTAssertEqual(LanguageChoice.supported.map(\.tag), tags)
        if appPath != nil {
            XCTAssertEqual(bundle.object(forInfoDictionaryKey: "CFBundleDevelopmentRegion") as? String, "en")
            XCTAssertEqual(bundle.object(forInfoDictionaryKey: "CFBundleLocalizations") as? [String], tags)
        }
        let en = try load("en")
        var startLabels = Set<String>()
        for choice in LanguageChoice.supported {
            let table = try load(choice.tag)
            language.select(choice, defaults: nil)
            startLabels.insert(language.text("cover.start"))
            for key in ["pin.length", "pin.saved", "help.first"] {
                let label = language.text(key)
                XCTAssertTrue(label.contains("4") && label.contains("18"), "\(choice.tag) \(key)")
            }
            XCTAssertTrue(language.text("unlock.long").contains("18"))
            XCTAssertEqual(Set(table.keys), Set(en.keys), choice.tag)
            for (key, value) in table {
                let context = "\(choice.tag) \(key)"
                let english = try XCTUnwrap(en[key])
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, context)
                XCTAssertEqual(placeholders(value), placeholders(english), context)
                // A translation can say “full” instead of “100%”. Check for stray format
                // specifiers only where tr() actually invokes String(format:).
                if !placeholders(english).isEmpty {
                    let remainder = value.replacing(#/%%|%ld|%@/#, with: "")
                    XCTAssertFalse(remainder.contains("%"), context)
                }
                if [.english, .thai, .russian].contains(choice) {
                    XCTAssertNil(value.range(of: #"\p{Han}"#, options: .regularExpression), context)
                }
                XCTAssertEqual(language.text(key), value, context)
            }
        }
        XCTAssertEqual(startLabels.count, tags.count)
    }
}
