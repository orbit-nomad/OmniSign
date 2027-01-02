import AppKit
@testable import OmniSignCore
import Testing
@testable import OmniSignApp

@MainActor
struct LanguageTests {
    @Test("Language changes are immediate and survive reopening the app")
    func languageSelection() throws {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "appLanguage")
        defer { defaults.set(saved, forKey: "appLanguage") }
        defaults.set("unsupported", forKey: "appLanguage")
        let store = RootStore()
        #expect(store.language == .system)
        #expect(!store.needsLocalizedDiagnostics)
        store.language = .english
        #expect(RootStore().language == .english)
        #expect(store.needsLocalizedDiagnostics)
        store.language = .italian
        #expect(RootStore().language == .italian)
        store.language = .simplifiedChinese
        #expect(WorkbenchSection.devices.title == "设备与应用")
        #expect(Formatting.countdown(3660) == "1 小时 1 分")
        #expect(RootStore().language == .simplifiedChinese)
        store.language = .system
        #expect(RootStore().language == .system)
        #expect(!store.needsLocalizedDiagnostics)
    }

    @Test("System language follows macOS preferences and defaults to English")
    func systemLanguage() {
        #expect(AppLanguage.preferred(for: ["zh-CN", "it-IT"]) == .simplifiedChinese)
        #expect(AppLanguage.preferred(for: ["zh-Hans-CN"]) == .simplifiedChinese)
        #expect(AppLanguage.preferred(for: ["it-IT", "zh-Hans"]) == .italian)
        #expect(AppLanguage.preferred(for: ["fr-FR"]) == .english)
    }

    @Test("All language packs have matching keys and resolve independently of macOS")
    func localizedResources() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
        let bundle = try #require(Bundle(url: resources))
        func keys(_ code: String) throws -> Set<String> {
            let path = resources.appendingPathComponent("\(code).lproj/Localizable.strings")
            let data = try Data(contentsOf: path)
            let entries = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
            #expect(entries.values.allSatisfy { !$0.isEmpty })
            return Set(entries.keys)
        }
        let english = try keys("en")
        for language in AppLanguage.allCases where language != .system {
            let translated = try keys(language.rawValue)
            #expect(english == translated)
        }
        #expect(AppLanguage.simplifiedChinese.string("通用", in: bundle) == "通用")
        #expect(AppLanguage.simplifiedChinese.string("1. 在 iPhone 或 iPad 上打开「设置」。", in: bundle).contains("Apple Watch"))
        #expect(AppLanguage.simplifiedChinese.locale.language.script?.identifier == "Hans")
        #expect(AppLanguage.english.string("通用", in: bundle) == "General")
        #expect(AppLanguage.italian.string("通用", in: bundle) == "Generali")
        #expect(AppLanguage.english.locale.language.languageCode == .english)
        #expect(AppLanguage.italian.locale.language.languageCode == .italian)
    }

}
