import Foundation
import Observation
import os

// MARK: - Supported App Languages

public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "system"
    case english = "en"
    case traditionalChinese = "zh-Hant"
    case simplifiedChinese = "zh-Hans"
    case japanese = "ja"
    case korean = "ko"
    case spanish = "es"
    case german = "de"
    case french = "fr"
    case portugueseBrazil = "pt-BR"
    case italian = "it"
    case dutch = "nl"
    case russian = "ru"
    case polish = "pl"
    case vietnamese = "vi"
    case thai = "th"

    public var id: String { rawValue }

    /// All concrete bundled language codes (excluding `.system`).
    public static var bundledLanguages: [AppLanguage] {
        allCases.filter { $0 != .system }
    }

    /// All concrete `.lproj` codes in canonical order.
    public static var bundledCodes: [String] {
        bundledLanguages.map(\.rawValue)
    }

    /// Native language name shown in the Settings picker so users can always recognize their own language.
    public var nativeDisplayName: String {
        switch self {
        case .system: return L10n.tr("System Default")
        case .english: return "English"
        case .traditionalChinese: return "繁體中文"
        case .simplifiedChinese: return "简体中文"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .spanish: return "Español"
        case .german: return "Deutsch"
        case .french: return "Français"
        case .portugueseBrazil: return "Português (Brasil)"
        case .italian: return "Italiano"
        case .dutch: return "Nederlands"
        case .russian: return "Русский"
        case .polish: return "Polski"
        case .vietnamese: return "Tiếng Việt"
        case .thai: return "ไทย"
        }
    }

    /// Maps an array of BCP-47 preferred language tags (such as `Locale.preferredLanguages`)
    /// to the closest supported `.lproj` code, falling back to `"en"`.
    public static func resolvedLanguageCode(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        for rawTag in preferredLanguages {
            let tag = rawTag.replacingOccurrences(of: "_", with: "-").lowercased()
            if tag == "en" || tag.hasPrefix("en-") { return "en" }
            if tag.hasPrefix("zh") {
                if tag.contains("hant") || tag.contains("-tw") || tag.contains("-hk") || tag.contains("-mo") {
                    return "zh-Hant"
                }
                return "zh-Hans"
            }
            if tag == "ja" || tag.hasPrefix("ja-") { return "ja" }
            if tag == "ko" || tag.hasPrefix("ko-") { return "ko" }
            if tag == "es" || tag.hasPrefix("es-") { return "es" }
            if tag == "de" || tag.hasPrefix("de-") { return "de" }
            if tag == "fr" || tag.hasPrefix("fr-") { return "fr" }
            if tag == "pt" || tag.hasPrefix("pt-") { return "pt-BR" }
            if tag == "it" || tag.hasPrefix("it-") { return "it" }
            if tag == "nl" || tag.hasPrefix("nl-") { return "nl" }
            if tag == "ru" || tag.hasPrefix("ru-") { return "ru" }
            if tag == "pl" || tag.hasPrefix("pl-") { return "pl" }
            if tag == "vi" || tag.hasPrefix("vi-") { return "vi" }
            if tag == "th" || tag.hasPrefix("th-") { return "th" }
        }
        return "en"
    }

    /// Resolves this selection into a concrete `.lproj` code.
    public func resolvedCode(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        if self == .system {
            return Self.resolvedLanguageCode(preferredLanguages: preferredLanguages)
        }
        return rawValue
    }
}

// MARK: - Thread-Safe Localization Lookup

public enum L10n {
    public static let storageKey = "appLanguageCode"

    private struct State {
        var selectedLanguage: AppLanguage
        var resolvedCode: String
        var hasExplicitOverride: Bool
        var bundleCache: [String: Bundle] = [:]
    }

    private static let isRunningTests: Bool = {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil {
            return true
        }
        let procName = ProcessInfo.processInfo.processName.lowercased()
        return procName.contains("xctest") || procName.contains("swiftpm-testing-helper")
    }()

    private static let lock = OSAllocatedUnfairLock<State>(initialState: {
        if isRunningTests {
            return State(selectedLanguage: .english, resolvedCode: "en", hasExplicitOverride: false)
        }
        let savedRaw = UserDefaults.standard.string(forKey: storageKey) ?? AppLanguage.system.rawValue
        let saved = AppLanguage(rawValue: savedRaw) ?? .system
        return State(
            selectedLanguage: saved,
            resolvedCode: saved.resolvedCode(),
            hasExplicitOverride: false
        )
    }())

    private enum TaskLocaleOverride {
        @TaskLocal static var resolvedCode: String?
    }

    /// Returns the currently selected language setting.
    public static var currentLanguage: AppLanguage {
        lock.withLock { $0.selectedLanguage }
    }

    /// Returns the resolved concrete `.lproj` language code currently active.
    public static var resolvedLanguageCode: String {
        if let overrideCode = TaskLocaleOverride.resolvedCode {
            return overrideCode
        }
        return lock.withLock { $0.resolvedCode }
    }

    /// Temporarily scopes localization lookups to a specific language within the current task
    /// without mutating global state (safe for concurrent tests and preview rendering).
    public static func withLanguage<T>(_ language: AppLanguage, _ body: () throws -> T) rethrows -> T {
        let code = (language == .system && isRunningTests) ? "en" : language.resolvedCode()
        return try TaskLocaleOverride.$resolvedCode.withValue(code, operation: body)
    }

    /// Returns a `Locale` matching the active language for SwiftUI `.environment(\.locale, ...)` and formatters.
    public static var effectiveLocale: Locale {
        Locale(identifier: resolvedLanguageCode)
    }

    /// Updates the active language immediately across `ChargerCore` and `VoltScope`.
    public static func setLanguage(_ language: AppLanguage) {
        let resolved: String
        if language == .system && isRunningTests {
            resolved = "en"
        } else {
            resolved = language.resolvedCode()
        }
        lock.withLock { state in
            state.selectedLanguage = language
            state.resolvedCode = resolved
            state.hasExplicitOverride = true
        }
    }

    /// Locates the `.lproj` bundle for a concrete language code across `Bundle.module` and `Bundle.main`.
    public static func bundle(for code: String) -> Bundle? {
        lock.withLock { state in
            if let cached = state.bundleCache[code] {
                return cached
            }
            let candidates: [Bundle] = [
                Bundle.module,
                Bundle.main
            ]
            for root in candidates {
                if let path = root.path(forResource: code, ofType: "lproj"),
                   let lproj = Bundle(path: path) {
                    state.bundleCache[code] = lproj
                    return lproj
                }
                if let lowerPath = root.path(forResource: code.lowercased(), ofType: "lproj"),
                   let lproj = Bundle(path: lowerPath) {
                    state.bundleCache[code] = lproj
                    return lproj
                }
            }
            return nil
        }
    }

    /// Translates a key using the active language bundle, falling back to English and then the key itself.
    public static func tr(_ key: String) -> String {
        let code = resolvedLanguageCode
        if let activeBundle = bundle(for: code) {
            let sentinel = "__VOLTSCOPE_MISSING_KEY__"
            let value = activeBundle.localizedString(forKey: key, value: sentinel, table: nil)
            if value != sentinel {
                return value
            }
        }
        if code != "en", let enBundle = bundle(for: "en") {
            let sentinel = "__VOLTSCOPE_MISSING_KEY__"
            let value = enBundle.localizedString(forKey: key, value: sentinel, table: nil)
            if value != sentinel {
                return value
            }
        }
        return key
    }

    /// Translates a format string key and interpolates arguments using the active locale.
    public static func tr(_ key: String, _ args: CVarArg...) -> String {
        let format = tr(key)
        return String(format: format, locale: effectiveLocale, arguments: args)
    }
}

// MARK: - Reactive Language Manager for SwiftUI

@MainActor
@Observable
public final class LanguageManager {
    public static let shared = LanguageManager()

    public var selectedLanguage: AppLanguage {
        didSet {
            guard selectedLanguage != oldValue else { return }
            UserDefaults.standard.set(selectedLanguage.rawValue, forKey: L10n.storageKey)
            L10n.setLanguage(selectedLanguage)
            revision &+= 1
            onLanguageChanged?()
        }
    }

    /// Incremented on every language change so SwiftUI scenes can trigger an immediate full re-render.
    public private(set) var revision: Int = 0

    /// Optional callback invoked when the language changes (e.g., to recompute live `ChargerCore` reports).
    public var onLanguageChanged: (() -> Void)?

    public var effectiveLocale: Locale {
        _ = revision
        return L10n.effectiveLocale
    }

    public var resolvedLanguageCode: String {
        _ = revision
        return L10n.resolvedLanguageCode
    }

    private init() {
        let savedRaw = UserDefaults.standard.string(forKey: L10n.storageKey) ?? AppLanguage.system.rawValue
        let saved = AppLanguage(rawValue: savedRaw) ?? .system
        self.selectedLanguage = saved
        L10n.setLanguage(saved)
    }
}
