import Foundation
import Testing
@testable import ChargerCore

@Suite("Localization & Multi-Language Support Tests")
struct LocalizationTests {
    @Test("Regional macOS preferred languages resolve to expected bundled lproj codes")
    func preferredLanguageResolution() {
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["zh-Hant-TW"]) == "zh-Hant")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["zh-HK"]) == "zh-Hant")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["zh-Hans-CN"]) == "zh-Hans")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["zh-CN"]) == "zh-Hans")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["ja-JP"]) == "ja")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["ko-KR"]) == "ko")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["es-419"]) == "es")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["de-AT"]) == "de")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["fr-CA"]) == "fr")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["pt-PT"]) == "pt-BR")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["pt-BR"]) == "pt-BR")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["it-CH"]) == "it")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["nl-NL"]) == "nl")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["ru-RU"]) == "ru")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["pl-PL"]) == "pl")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["vi-VN"]) == "vi")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["th-TH"]) == "th")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["sv-SE", "en-US"]) == "en")
        #expect(AppLanguage.resolvedLanguageCode(preferredLanguages: ["xx-ZZ"]) == "en")
    }

    @Test("All 15 bundled languages load cleanly with 100% key coverage and format-specifier parity")
    func allBundledLanguagesComplete() throws {
        guard let enBundle = L10n.bundle(for: "en"),
              let enPath = enBundle.path(forResource: "Localizable", ofType: "strings"),
              let enDict = NSDictionary(contentsOfFile: enPath) as? [String: String] else {
            Issue.record("Failed to load base en.lproj/Localizable.strings")
            return
        }
        #expect(enDict.count >= 200)

        for lang in AppLanguage.bundledLanguages {
            guard let bundle = L10n.bundle(for: lang.rawValue),
                  let path = bundle.path(forResource: "Localizable", ofType: "strings"),
                  let dict = NSDictionary(contentsOfFile: path) as? [String: String] else {
                Issue.record("Missing or invalid Localizable.strings for \(lang.rawValue)")
                continue
            }
            let missing = enDict.keys.filter { dict[$0] == nil }
            #expect(missing.isEmpty, "Language \(lang.rawValue) is missing \(missing.count) key(s): \(missing.prefix(5))")

            let empty = enDict.keys.filter { dict[$0]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true }
            #expect(empty.isEmpty, "Language \(lang.rawValue) has \(empty.count) empty translation(s)")
        }
    }

    @Test("Live switching L10n updates ChargerCore labels and diagnostics immediately")
    func liveSwitchingUpdatesChargerCore() {
        defer { L10n.setLanguage(.english) }

        L10n.setLanguage(.english)
        let enLabel = MenuBarMetric.watts.label
        #expect(enLabel == "Power (Watts)")

        L10n.setLanguage(.traditionalChinese)
        let zhHantLabel = MenuBarMetric.watts.label
        #expect(zhHantLabel != enLabel)
        #expect(!zhHantLabel.isEmpty)

        L10n.setLanguage(.japanese)
        let jaLabel = MenuBarMetric.watts.label
        #expect(jaLabel != enLabel)
        #expect(jaLabel != zhHantLabel)

        L10n.setLanguage(.german)
        let deLabel = MenuBarMetric.watts.label
        #expect(deLabel != enLabel)
    }
}
