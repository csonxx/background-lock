import Foundation
import Observation

enum LanguageChoice: String {
    case system, chinese, english

    func resolve(preferred: [String]) -> LanguageChoice {
        if self != .system { return self }
        for tag in preferred {
            switch Locale.Language(identifier: tag).languageCode?.identifier {
            case "zh": return .chinese
            case "en": return .english
            default: continue
            }
        }
        return .english
    }
}

@MainActor @Observable
final class Localization {
    static let shared = Localization()
    private static let preference = "interfaceLanguage"

    private(set) var choice: LanguageChoice
    private let systemLanguage: LanguageChoice
    private let english: Bundle
    private let chinese: Bundle

    var isChinese: Bool { (choice == .system ? systemLanguage : choice) == .chinese }
    var locale: Locale { Locale(identifier: isChinese ? "zh_CN" : "en_US") }

    // Finder uses the app's InfoPlist.strings. SwiftPM tests use the resource bundle.
    init(defaults: UserDefaults = .standard, preferred: [String] = Locale.preferredLanguages,
         bundle: Bundle = .main) {
        choice = LanguageChoice(rawValue: defaults.string(forKey: Self.preference) ?? "") ?? .system
        systemLanguage = LanguageChoice.system.resolve(preferred: preferred)
        let resources = bundle.bundleIdentifier == "local.backgroundlock" ? bundle : Bundle.module
        func localizedBundle(_ name: String) -> Bundle {
            // SwiftPM normalizes language directory names to lowercase.
            for folder in [name, name.lowercased()] {
                if let url = resources.resourceURL?.appendingPathComponent(folder + ".lproj"),
                   let bundle = Bundle(url: url) { return bundle }
            }
            return resources
        }
        english = localizedBundle("en")
        chinese = localizedBundle("zh-Hans")
    }

    func select(_ choice: LanguageChoice, defaults: UserDefaults? = .standard) {
        self.choice = choice
        defaults?.set(choice.rawValue, forKey: Self.preference)
    }

    func text(_ key: String) -> String {
        let bundle = isChinese ? chinese : english
        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }
}

@MainActor
func tr(_ key: String, _ arguments: CVarArg...) -> String {
    let format = Localization.shared.text(key)
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}
