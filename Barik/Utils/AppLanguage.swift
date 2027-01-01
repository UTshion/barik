import Foundation

/// Which language Barik's texts are in.
///
/// `language` in the config comes first. With "auto", or without the key, macOS decides: the
/// language set for Barik in System Settings › General › Language & Region › Applications, then
/// the order of preferred languages. A language Barik has no texts for gets English.
enum AppLanguage {
    /// `language` from the config, set each time the config is read.
    static var setting = "auto" {
        didSet {
            guard setting != oldValue else { return }
            localization = findLocalization(setting)
            bundle = makeBundle(localization)
            locale = makeLocale(localization)
        }
    }

    /// The chosen localization; nil leaves the choice to macOS.
    private(set) static var localization: String?
    private(set) static var bundle = Bundle.main
    /// For dates: the chosen language with the region's own conventions, such as its clock.
    private(set) static var locale = Locale.current

    static var isJapanese: Bool {
        (localization ?? Bundle.main.preferredLocalizations.first) == "ja"
    }

    private static func findLocalization(_ setting: String) -> String? {
        guard setting.lowercased() != "auto" else { return nil }
        let wanted = Locale.Language(identifier: setting).languageCode
        let best = Bundle.preferredLocalizations(
            from: Bundle.main.localizations, forPreferences: [setting]
        ).first
        // Without a match this answers the first localization: that is not what was asked for.
        guard let best, Locale.Language(identifier: best).languageCode == wanted else {
            print("Unknown language in the config: \(setting)")
            return nil
        }
        return best
    }

    private static func makeBundle(_ localization: String?) -> Bundle {
        localization
            .flatMap { Bundle.main.path(forResource: $0, ofType: "lproj") }
            .flatMap(Bundle.init(path:)) ?? .main
    }

    private static func makeLocale(_ localization: String?) -> Locale {
        guard let localization else { return .current }
        var components = Locale.Components(locale: .current)
        let language = Locale.Language(identifier: localization)
        components.languageComponents.languageCode = language.languageCode
        components.languageComponents.script = language.script
        return Locale(components: components)
    }
}

/// The text in Barik's language. Use it in place of a bare `Text("…")`, which would follow macOS
/// even when the config names another language.
func L(_ text: String.LocalizationValue) -> String {
    String(localized: text, bundle: AppLanguage.bundle)
}
