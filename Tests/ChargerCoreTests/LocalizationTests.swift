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

    private static func extractFormatSpecifiers(from text: String) -> [String] {
        var specs: [String] = []
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if chars[i] == "%" {
                if i + 1 < chars.count && chars[i + 1] == "%" {
                    i += 2
                    continue
                }
                var j = i + 1
                // Optional positional index (e.g. 1$)
                let start = j
                while j < chars.count && chars[j].isNumber { j += 1 }
                if j > start && j < chars.count && chars[j] == "$" {
                    j += 1
                } else {
                    j = start
                }
                // Flags, width, precision, length modifiers
                while j < chars.count && "-+ #0".contains(chars[j]) { j += 1 }
                while j < chars.count && chars[j].isNumber { j += 1 }
                if j < chars.count && chars[j] == "." {
                    j += 1
                    while j < chars.count && chars[j].isNumber { j += 1 }
                }
                while j < chars.count && "hlqztj".contains(chars[j]) { j += 1 }
                if j < chars.count {
                    specs.append(String(chars[i...j]))
                    i = j + 1
                    continue
                } else {
                    specs.append("%")
                }
            }
            i += 1
        }
        return specs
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

            // Verify format-specifier counts match for all parameterized keys (catches unescaped % like "100%")
            for (key, enVal) in enDict {
                let enSpecs = Self.extractFormatSpecifiers(from: enVal)
                guard !enSpecs.isEmpty, let trVal = dict[key] else { continue }
                let trSpecs = Self.extractFormatSpecifiers(from: trVal)
                #expect(
                    trSpecs.count == enSpecs.count,
                    "Format specifier mismatch in \(lang.rawValue) for key '\(key)': expected \(enSpecs) got \(trSpecs) in '\(trVal)'"
                )
            }
        }
    }

    @Test("Live switching L10n updates ChargerCore labels and diagnostics immediately")
    func liveSwitchingUpdatesChargerCore() {
        let enLabel = L10n.withLanguage(.english) { MenuBarMetric.watts.label }
        #expect(enLabel == "Power (Watts)")

        let zhHantLabel = L10n.withLanguage(.traditionalChinese) { MenuBarMetric.watts.label }
        #expect(zhHantLabel != enLabel)
        #expect(!zhHantLabel.isEmpty)

        let jaLabel = L10n.withLanguage(.japanese) { MenuBarMetric.watts.label }
        #expect(jaLabel != enLabel)
        #expect(jaLabel != zhHantLabel)

        let deLabel = L10n.withLanguage(.german) { MenuBarMetric.watts.label }
        #expect(deLabel != enLabel)

        // Verify previously crashing Top-Up restore format string renders safely in es/fr/pt-BR
        for lang in [AppLanguage.spanish, .french, .portugueseBrazil] {
            let formatted = L10n.withLanguage(lang) {
                L10n.tr("Top-Up complete — restored %@", "80%")
            }
            #expect(formatted.contains("80%"))
            #expect(formatted.contains("100%"))
        }
    }
}
