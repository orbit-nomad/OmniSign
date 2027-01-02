import Foundation

public enum AppLanguage: String, CaseIterable, Sendable {
    case system
    case italian = "it"
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    public static var current: AppLanguage {
        get { UserDefaults.standard.string(forKey: "appLanguage").flatMap(Self.init(rawValue:)) ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "appLanguage") }
    }

    static func preferred(for preferences: [String]) -> AppLanguage {
        let supported = [english.rawValue, italian.rawValue, simplifiedChinese.rawValue]
        return Bundle.preferredLocalizations(from: supported, forPreferences: preferences)
            .first.flatMap(Self.init(rawValue:)) ?? .english
    }

    private static let systemLanguage = preferred(for: Locale.preferredLanguages)
    public var resolved: AppLanguage { self == .system ? Self.systemLanguage : self }

    public var locale: Locale {
        let language = Locale.Language(identifier: resolved.rawValue)
        if Locale.current.language.isEquivalent(to: language) { return .current }
        return Locale(languageCode: language.languageCode, script: language.script, languageRegion: Locale.current.region)
    }

    public func string(_ key: String, in bundle: Bundle = .main) -> String {
        let translations = bundle.url(forResource: resolved.rawValue, withExtension: "lproj").flatMap(Bundle.init(url:))
        return (translations ?? bundle).localizedString(forKey: key, value: nil, table: nil)
    }

    public var title: String {
        switch self {
        case .system: tr("System default", "Lingua di sistema", "跟随系统")
        case .italian: "Italiano"
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }
}

public func tr(_ english: @autoclosure () -> String, _ italian: @autoclosure () -> String,
               _ chinese: @autoclosure () -> String) -> String {
    switch AppLanguage.current.resolved {
    case .italian: italian()
    case .simplifiedChinese: chinese()
    case .english, .system: english()
    }
}

public func localized(_ key: String) -> String {
    AppLanguage.current.string(key)
}
