import Foundation
import Observation

enum LanguageChoice: String, CaseIterable {
    // Keep the original raw values for existing preferences.
    case english, japanese, thai, chinese, traditionalChinese, russian, system

    static let supported = allCases.filter { $0 != .system }

    var tag: String {
        switch self {
        case .english: "en"
        case .japanese: "ja"
        case .thai: "th"
        case .chinese: "zh-Hans"
        case .traditionalChinese: "zh-Hant"
        case .russian: "ru"
        case .system: preconditionFailure("Resolve the system language before loading resources")
        }
    }

    @MainActor var name: String {
        switch self {
        case .english: "English"
        case .japanese: "日本語"
        case .thai: "ไทย"
        case .chinese: "简体中文"
        case .traditionalChinese: "繁體中文"
        case .russian: "Русский"
        case .system: tr("language.system")
        }
    }

    func resolve(preferred: [String]) -> LanguageChoice {
        guard self == .system else { return self }
        for tag in preferred {
            let language = Locale.Language(identifier: tag)
            switch language.languageCode?.identifier {
            case "zh": return language.script?.identifier == "Hant" ? .traditionalChinese : .chinese
            case "en": return .english
            case "ja": return .japanese
            case "th": return .thai
            case "ru": return .russian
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
    private let bundles: [LanguageChoice: Bundle]

    var active: LanguageChoice { choice == .system ? systemLanguage : choice }
    var locale: Locale { Locale(identifier: active.tag) }
    var listSeparator: String {
        switch active {
        case .chinese, .traditionalChinese, .japanese: "、"
        default: ", "
        }
    }

    // Finder uses the app's InfoPlist.strings. SwiftPM tests use the resource bundle.
    init(defaults: UserDefaults = .standard, preferred: [String] = Locale.preferredLanguages,
         bundle: Bundle = .main) {
        choice = LanguageChoice(rawValue: defaults.string(forKey: Self.preference) ?? "") ?? .english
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
        bundles = Dictionary(uniqueKeysWithValues: LanguageChoice.supported.map { ($0, localizedBundle($0.tag)) })
    }

    func select(_ choice: LanguageChoice, defaults: UserDefaults? = .standard) {
        self.choice = choice
        defaults?.set(choice.rawValue, forKey: Self.preference)
    }

    func text(_ key: String) -> String {
        let fallback = bundles[.english]?.localizedString(forKey: key, value: nil, table: nil) ?? key
        guard active != .english else { return fallback }
        return bundles[active]?.localizedString(forKey: key, value: fallback, table: nil) ?? fallback
    }
}

@MainActor
func tr(_ key: String, _ arguments: CVarArg...) -> String {
    let format = Localization.shared.text(key)
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}
