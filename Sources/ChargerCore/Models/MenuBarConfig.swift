import Foundation

// MARK: - Customizable Menu Bar & Popover Configuration

public enum MenuBarIconStyle: String, Sendable, Codable, CaseIterable, Identifiable {
    case batteryGauge = "batteryGauge"
    case batteryPercentInside = "batteryPercentInside"
    case radialRing = "radialRing"
    case powerSparkline = "powerSparkline"
    case boltOnly = "boltOnly"
    case sfSymbol = "sfSymbol"
    case none = "none"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .batteryGauge: return L10n.tr("Precision Battery Gauge (0–100%)")
        case .batteryPercentInside: return L10n.tr("Battery Pill with % + Charge Bolt")
        case .radialRing: return L10n.tr("Radial SoC Dial")
        case .powerSparkline: return L10n.tr("Live Power Oscilloscope Trace")
        case .boltOnly: return L10n.tr("Bolt / Plug Icon Only")
        case .sfSymbol: return L10n.tr("Dynamic SF Symbol")
        case .none: return L10n.tr("None (Text Only)")
        }
    }
}

public enum MenuBarIconPosition: String, Sendable, Codable, CaseIterable, Identifiable {
    case leading = "leading"
    case trailing = "trailing"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .leading: return L10n.tr("Left of Text")
        case .trailing: return L10n.tr("Right of Text")
        }
    }
}

public enum MenuBarMetric: String, Sendable, Codable, CaseIterable, Identifiable {
    case watts = "watts"
    case soc = "soc"
    case timeRemaining = "timeRemaining"
    case voltageCurrent = "voltageCurrent"
    case temperature = "temperature"
    case grade = "grade"
    case fanRPM = "fanRPM"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .watts: return L10n.tr("Power (Watts)")
        case .soc: return L10n.tr("Battery Percentage (%)")
        case .timeRemaining: return L10n.tr("Time Remaining / To Full")
        case .voltageCurrent: return L10n.tr("Voltage & Current (VBUS / IBUS)")
        case .temperature: return L10n.tr("Battery Temperature (°C)")
        case .grade: return L10n.tr("Charger Grade (AC Only)")
        case .fanRPM: return L10n.tr("Cooling Fan Speed (RPM)")
        }
    }
}

public enum MenuBarPowerMode: String, Sendable, Codable, CaseIterable, Identifiable {
    case auto = "auto"
    case netBattery = "netBattery"
    case dcIn = "dcIn"
    case systemLoad = "systemLoad"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return L10n.tr("Auto (Input W on AC · Load W on Battery)")
        case .netBattery: return L10n.tr("Net Battery Flow (+Charge / -Drain)")
        case .dcIn: return L10n.tr("Wall / DC-In Watts")
        case .systemLoad: return L10n.tr("Total System Load Watts")
        }
    }
}

public enum MenuBarSeparator: String, Sendable, Codable, CaseIterable, Identifiable {
    case space = "space"
    case dot = "dot"
    case pipe = "pipe"
    case slash = "slash"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .space: return L10n.tr("Space")
        case .dot: return L10n.tr("Middle Dot (·)")
        case .pipe: return L10n.tr("Pipe (|)")
        case .slash: return L10n.tr("Slash (/)")
        }
    }

    public var delimiter: String {
        switch self {
        case .space: return " "
        case .dot: return " · "
        case .pipe: return " | "
        case .slash: return " / "
        }
    }
}

public enum MenuBarLayoutStyle: String, Sendable, Codable, CaseIterable, Identifiable {
    case singleLine = "singleLine"
    case stacked = "stacked"
    case tagged = "tagged"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .singleLine: return L10n.tr("Single Line")
        case .stacked: return L10n.tr("Compact 2-Line Stacked")
        case .tagged: return L10n.tr("Tagged Bench Readout (IN / BAT)")
        }
    }
}

public enum MenuBarFontSize: String, Sendable, Codable, CaseIterable, Identifiable {
    case compact = "compact"
    case standard = "standard"
    case large = "large"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .compact: return L10n.tr("Compact")
        case .standard: return L10n.tr("Standard")
        case .large: return L10n.tr("Large")
        }
    }

    public var pointSize: Double {
        switch self {
        case .compact: return 10.5
        case .standard: return 11.5
        case .large: return 13.0
        }
    }
}

public enum MenuBarFontWeight: String, Sendable, Codable, CaseIterable, Identifiable {
    case regular = "regular"
    case medium = "medium"
    case semibold = "semibold"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .regular: return L10n.tr("Regular")
        case .medium: return L10n.tr("Medium")
        case .semibold: return L10n.tr("Semibold")
        }
    }
}

public enum MenuBarColorMode: String, Sendable, Codable, CaseIterable, Identifiable {
    case monochrome = "monochrome"
    case semantic = "semantic"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .monochrome: return L10n.tr("System Monochrome (Adaptive)")
        case .semantic: return L10n.tr("Semantic Color (Green / Orange / Red)")
        }
    }
}

/// Per-state (AC or Battery) status-item appearance profile.
public struct MenuBarStatusProfile: Sendable, Codable, Hashable {
    public var iconStyle: MenuBarIconStyle
    public var iconPosition: MenuBarIconPosition
    public var enabledMetrics: [MenuBarMetric]
    public var powerMode: MenuBarPowerMode
    public var wattsDecimals: Int
    public var separator: MenuBarSeparator
    public var layoutStyle: MenuBarLayoutStyle
    public var fontSize: MenuBarFontSize
    public var fontWeight: MenuBarFontWeight
    public var monospacedFont: Bool
    public var colorMode: MenuBarColorMode

    public init(
        iconStyle: MenuBarIconStyle = .batteryGauge,
        iconPosition: MenuBarIconPosition = .leading,
        enabledMetrics: [MenuBarMetric] = [.watts, .soc],
        powerMode: MenuBarPowerMode = .auto,
        wattsDecimals: Int = 0,
        separator: MenuBarSeparator = .space,
        layoutStyle: MenuBarLayoutStyle = .singleLine,
        fontSize: MenuBarFontSize = .standard,
        fontWeight: MenuBarFontWeight = .medium,
        monospacedFont: Bool = true,
        colorMode: MenuBarColorMode = .monochrome
    ) {
        self.iconStyle = iconStyle
        self.iconPosition = iconPosition
        self.enabledMetrics = enabledMetrics
        self.powerMode = powerMode
        self.wattsDecimals = min(1, max(0, wattsDecimals))
        self.separator = separator
        self.layoutStyle = layoutStyle
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.monospacedFont = monospacedFont
        self.colorMode = colorMode
    }

    public static let defaultBatteryProfile = MenuBarStatusProfile(
        iconStyle: .batteryGauge,
        iconPosition: .leading,
        enabledMetrics: [.soc, .timeRemaining],
        powerMode: .auto,
        wattsDecimals: 0,
        separator: .dot,
        layoutStyle: .singleLine,
        fontSize: .standard,
        fontWeight: .medium,
        monospacedFont: true,
        colorMode: .monochrome
    )
}

// MARK: - Popover Customization Models

public enum PopoverSectionID: String, Sendable, Codable, CaseIterable, Identifiable {
    case powerSplit = "powerSplit"
    case usageHistory = "usageHistory"
    case powerAndTime = "powerAndTime"
    case batteryHealth = "batteryHealth"
    case powerAdapter = "powerAdapter"
    case fans = "fans"
    case topProcesses = "topProcesses"
    case chargeLimiter = "chargeLimiter"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .powerSplit: return L10n.tr("Live Power Flow Strip (In / Sys / Bat)")
        case .usageHistory: return L10n.tr("24-Hour Usage History Chart")
        case .powerAndTime: return L10n.tr("Power & Time Summary")
        case .batteryHealth: return L10n.tr("Battery Health & Temperature")
        case .powerAdapter: return L10n.tr("Power Adapter & Active Port")
        case .fans: return L10n.tr("Cooling Fans (RPM)")
        case .topProcesses: return L10n.tr("Top Processes (Est. CPU Share)")
        case .chargeLimiter: return L10n.tr("Charge Limiter Quick Controls")
        }
    }

    public static let defaultOrder: [PopoverSectionID] = [
        .powerSplit,
        .usageHistory,
        .powerAndTime,
        .batteryHealth,
        .powerAdapter,
        .fans,
        .topProcesses,
        .chargeLimiter
    ]

    public static let defaultEnabled: Set<PopoverSectionID> = [
        .powerSplit,
        .usageHistory,
        .powerAndTime,
        .batteryHealth,
        .powerAdapter,
        .topProcesses,
        .chargeLimiter
    ]
}

public enum PopoverWidthOption: String, Sendable, Codable, CaseIterable, Identifiable {
    case compact = "compact"
    case standard = "standard"
    case wide = "wide"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .compact: return L10n.tr("Compact (320 pt)")
        case .standard: return L10n.tr("Standard (364 pt)")
        case .wide: return L10n.tr("Wide (420 pt)")
        }
    }

    public var points: Double {
        switch self {
        case .compact: return 320
        case .standard: return 364
        case .wide: return 420
        }
    }
}

public enum PopoverDensity: String, Sendable, Codable, CaseIterable, Identifiable {
    case compact = "compact"
    case comfortable = "comfortable"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .compact: return L10n.tr("Compact")
        case .comfortable: return L10n.tr("Comfortable")
        }
    }
}

public enum PopoverHeroMetric: String, Sendable, Codable, CaseIterable, Identifiable {
    case autoPower = "autoPower"
    case netBattery = "netBattery"
    case batteryPercent = "batteryPercent"
    case timeRemaining = "timeRemaining"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .autoPower: return L10n.tr("Live Power (In W on AC / Load W on Battery)")
        case .netBattery: return L10n.tr("Net Battery Flow (+Charge / -Drain)")
        case .batteryPercent: return L10n.tr("Battery Percentage")
        case .timeRemaining: return L10n.tr("Time Remaining / To Full")
        }
    }
}

public struct PopoverConfig: Sendable, Codable, Hashable {
    public var width: PopoverWidthOption
    public var density: PopoverDensity
    public var maxBodyHeight: Int
    public var showHeroRing: Bool
    public var showHeroGradeBadge: Bool
    public var compactHeroHeader: Bool
    public var heroMetric: PopoverHeroMetric
    public var sectionOrder: [PopoverSectionID]
    public var enabledSections: [PopoverSectionID]
    public var topProcessCount: Int

    public init(
        width: PopoverWidthOption = .standard,
        density: PopoverDensity = .comfortable,
        maxBodyHeight: Int = 460,
        showHeroRing: Bool = true,
        showHeroGradeBadge: Bool = true,
        compactHeroHeader: Bool = false,
        heroMetric: PopoverHeroMetric = .autoPower,
        sectionOrder: [PopoverSectionID] = PopoverSectionID.defaultOrder,
        enabledSections: [PopoverSectionID] = PopoverSectionID.defaultOrder.filter { PopoverSectionID.defaultEnabled.contains($0) },
        topProcessCount: Int = 4
    ) {
        self.width = width
        self.density = density
        self.maxBodyHeight = min(640, max(240, maxBodyHeight))
        self.showHeroRing = showHeroRing
        self.showHeroGradeBadge = showHeroGradeBadge
        self.compactHeroHeader = compactHeroHeader
        self.heroMetric = heroMetric
        self.sectionOrder = Self.normalizedOrder(sectionOrder)
        self.enabledSections = enabledSections
        self.topProcessCount = min(8, max(2, topProcessCount))
    }

    public func isEnabled(_ section: PopoverSectionID) -> Bool {
        enabledSections.contains(section)
    }

    public mutating func setEnabled(_ section: PopoverSectionID, _ enabled: Bool) {
        if enabled {
            if !enabledSections.contains(section) {
                enabledSections.append(section)
            }
        } else {
            enabledSections.removeAll { $0 == section }
        }
    }

    public var orderedEnabledSections: [PopoverSectionID] {
        Self.normalizedOrder(sectionOrder).filter { enabledSections.contains($0) }
    }

    public static func normalizedOrder(_ raw: [PopoverSectionID]) -> [PopoverSectionID] {
        var result: [PopoverSectionID] = []
        for item in raw where !result.contains(item) {
            result.append(item)
        }
        for fallback in PopoverSectionID.defaultOrder where !result.contains(fallback) {
            result.append(fallback)
        }
        return result
    }
}

/// Legacy popover sections payload preserved for smooth migration from earlier settings.
public struct MenuBarPopoverSections: Sendable, Codable, Hashable {
    public var showUsageHistory: Bool
    public var showPowerAndTime: Bool
    public var showBatteryHealth: Bool
    public var showPowerAdapter: Bool
    public var showTopProcesses: Bool
    public var showFans: Bool
    public var showChargeLimiter: Bool

    public init(
        showUsageHistory: Bool = true,
        showPowerAndTime: Bool = true,
        showBatteryHealth: Bool = true,
        showPowerAdapter: Bool = true,
        showTopProcesses: Bool = true,
        showFans: Bool = false,
        showChargeLimiter: Bool = true
    ) {
        self.showUsageHistory = showUsageHistory
        self.showPowerAndTime = showPowerAndTime
        self.showBatteryHealth = showBatteryHealth
        self.showPowerAdapter = showPowerAdapter
        self.showTopProcesses = showTopProcesses
        self.showFans = showFans
        self.showChargeLimiter = showChargeLimiter
    }

    public func toPopoverConfig() -> PopoverConfig {
        var enabled: [PopoverSectionID] = [.powerSplit]
        if showUsageHistory { enabled.append(.usageHistory) }
        if showPowerAndTime { enabled.append(.powerAndTime) }
        if showBatteryHealth { enabled.append(.batteryHealth) }
        if showPowerAdapter { enabled.append(.powerAdapter) }
        if showFans { enabled.append(.fans) }
        if showTopProcesses { enabled.append(.topProcesses) }
        if showChargeLimiter { enabled.append(.chargeLimiter) }
        return PopoverConfig(enabledSections: enabled)
    }
}

// MARK: - Root MenuBarConfig

public struct MenuBarConfig: Sendable, Codable, Hashable {
    public static let storageKey = "menuBarConfigJSON"
    public static let legacyFormatKey = "menuBarFormat"

    public var primaryProfile: MenuBarStatusProfile
    public var separateBatteryProfile: Bool
    public var batteryProfile: MenuBarStatusProfile
    public var popover: PopoverConfig

    // Convenience forwarding accessors to primaryProfile for backwards compatibility & concise call sites
    public var iconStyle: MenuBarIconStyle {
        get { primaryProfile.iconStyle }
        set { primaryProfile.iconStyle = newValue }
    }
    public var iconPosition: MenuBarIconPosition {
        get { primaryProfile.iconPosition }
        set { primaryProfile.iconPosition = newValue }
    }
    public var enabledMetrics: [MenuBarMetric] {
        get { primaryProfile.enabledMetrics }
        set { primaryProfile.enabledMetrics = newValue }
    }
    public var powerMode: MenuBarPowerMode {
        get { primaryProfile.powerMode }
        set { primaryProfile.powerMode = newValue }
    }
    public var wattsDecimals: Int {
        get { primaryProfile.wattsDecimals }
        set { primaryProfile.wattsDecimals = min(1, max(0, newValue)) }
    }
    public var separator: MenuBarSeparator {
        get { primaryProfile.separator }
        set { primaryProfile.separator = newValue }
    }
    public var layoutStyle: MenuBarLayoutStyle {
        get { primaryProfile.layoutStyle }
        set { primaryProfile.layoutStyle = newValue }
    }
    public var monospacedFont: Bool {
        get { primaryProfile.monospacedFont }
        set { primaryProfile.monospacedFont = newValue }
    }
    public var colorMode: MenuBarColorMode {
        get { primaryProfile.colorMode }
        set { primaryProfile.colorMode = newValue }
    }

    public func activeProfile(isExternalConnected: Bool) -> MenuBarStatusProfile {
        if separateBatteryProfile && !isExternalConnected {
            return batteryProfile
        }
        return primaryProfile
    }

    public init(
        iconStyle: MenuBarIconStyle = .batteryGauge,
        iconPosition: MenuBarIconPosition = .leading,
        enabledMetrics: [MenuBarMetric] = [.watts, .soc],
        powerMode: MenuBarPowerMode = .auto,
        wattsDecimals: Int = 0,
        separator: MenuBarSeparator = .space,
        layoutStyle: MenuBarLayoutStyle = .singleLine,
        fontSize: MenuBarFontSize = .standard,
        fontWeight: MenuBarFontWeight = .medium,
        monospacedFont: Bool = true,
        colorMode: MenuBarColorMode = .monochrome,
        separateBatteryProfile: Bool = false,
        batteryProfile: MenuBarStatusProfile = .defaultBatteryProfile,
        popover: PopoverConfig = .init()
    ) {
        self.primaryProfile = MenuBarStatusProfile(
            iconStyle: iconStyle,
            iconPosition: iconPosition,
            enabledMetrics: enabledMetrics,
            powerMode: powerMode,
            wattsDecimals: wattsDecimals,
            separator: separator,
            layoutStyle: layoutStyle,
            fontSize: fontSize,
            fontWeight: fontWeight,
            monospacedFont: monospacedFont,
            colorMode: colorMode
        )
        self.separateBatteryProfile = separateBatteryProfile
        self.batteryProfile = batteryProfile
        self.popover = popover
    }

    private enum CodingKeys: String, CodingKey {
        case primaryProfile, separateBatteryProfile, batteryProfile, popover
        // Legacy flat keys
        case iconStyle, enabledMetrics, powerMode, wattsDecimals, separator, layoutStyle, monospacedFont, colorMode, popoverSections
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let profile = try c.decodeIfPresent(MenuBarStatusProfile.self, forKey: .primaryProfile) {
            self.primaryProfile = profile
            self.separateBatteryProfile = try c.decodeIfPresent(Bool.self, forKey: .separateBatteryProfile) ?? false
            self.batteryProfile = try c.decodeIfPresent(MenuBarStatusProfile.self, forKey: .batteryProfile) ?? .defaultBatteryProfile
            self.popover = try c.decodeIfPresent(PopoverConfig.self, forKey: .popover) ?? .init()
        } else {
            // Migrate v1 flat MenuBarConfig JSON smoothly
            let icon = try c.decodeIfPresent(MenuBarIconStyle.self, forKey: .iconStyle) ?? .batteryGauge
            let metrics = try c.decodeIfPresent([MenuBarMetric].self, forKey: .enabledMetrics) ?? [.watts, .soc]
            let pMode = try c.decodeIfPresent(MenuBarPowerMode.self, forKey: .powerMode) ?? .auto
            let dec = try c.decodeIfPresent(Int.self, forKey: .wattsDecimals) ?? 0
            let sep = try c.decodeIfPresent(MenuBarSeparator.self, forKey: .separator) ?? .space
            let layout = try c.decodeIfPresent(MenuBarLayoutStyle.self, forKey: .layoutStyle) ?? .singleLine
            let mono = try c.decodeIfPresent(Bool.self, forKey: .monospacedFont) ?? true
            let color = try c.decodeIfPresent(MenuBarColorMode.self, forKey: .colorMode) ?? .monochrome
            let legacyPop = try c.decodeIfPresent(MenuBarPopoverSections.self, forKey: .popoverSections)
            self.primaryProfile = MenuBarStatusProfile(
                iconStyle: icon,
                enabledMetrics: metrics,
                powerMode: pMode,
                wattsDecimals: dec,
                separator: sep,
                layoutStyle: layout,
                monospacedFont: mono,
                colorMode: color
            )
            self.separateBatteryProfile = false
            self.batteryProfile = .defaultBatteryProfile
            self.popover = legacyPop?.toPopoverConfig() ?? .init()
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(primaryProfile, forKey: .primaryProfile)
        try c.encode(separateBatteryProfile, forKey: .separateBatteryProfile)
        try c.encode(batteryProfile, forKey: .batteryProfile)
        try c.encode(popover, forKey: .popover)
    }

    // MARK: - Presets

    public static let standard = MenuBarConfig()

    public static let compactStacked = MenuBarConfig(
        iconStyle: .batteryGauge,
        enabledMetrics: [.watts, .soc],
        powerMode: .auto,
        wattsDecimals: 0,
        separator: .space,
        layoutStyle: .stacked,
        monospacedFont: true,
        colorMode: .monochrome
    )

    public static let benchOscilloscope = MenuBarConfig(
        iconStyle: .powerSparkline,
        enabledMetrics: [.watts, .soc],
        powerMode: .auto,
        wattsDecimals: 1,
        separator: .dot,
        layoutStyle: .tagged,
        monospacedFont: true,
        colorMode: .semantic
    )

    public static let radialDial = MenuBarConfig(
        iconStyle: .radialRing,
        enabledMetrics: [.watts, .timeRemaining],
        powerMode: .netBattery,
        wattsDecimals: 0,
        separator: .dot,
        layoutStyle: .singleLine,
        monospacedFont: true,
        colorMode: .semantic
    )

    public static let proBench = MenuBarConfig(
        iconStyle: .batteryGauge,
        enabledMetrics: [.grade, .watts, .voltageCurrent, .soc],
        powerMode: .auto,
        wattsDecimals: 1,
        separator: .dot,
        layoutStyle: .singleLine,
        monospacedFont: true,
        colorMode: .semantic,
        separateBatteryProfile: true,
        batteryProfile: MenuBarStatusProfile(
            iconStyle: .batteryGauge,
            enabledMetrics: [.watts, .soc, .timeRemaining],
            powerMode: .auto,
            wattsDecimals: 1,
            separator: .dot,
            layoutStyle: .singleLine,
            monospacedFont: true,
            colorMode: .semantic
        )
    )

    public static let minimalGauge = MenuBarConfig(
        iconStyle: .batteryPercentInside,
        enabledMetrics: [],
        powerMode: .auto,
        wattsDecimals: 0,
        separator: .space,
        layoutStyle: .singleLine,
        monospacedFont: true,
        colorMode: .monochrome
    )

    // MARK: - Persistence & Legacy Migration

    public static func decode(from jsonString: String, legacyFormat: String? = nil) -> MenuBarConfig {
        if !jsonString.isEmpty,
           let data = jsonString.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(MenuBarConfig.self, from: data) {
            return decoded
        }
        switch legacyFormat {
        case "wattsOnly":
            return MenuBarConfig(iconStyle: .batteryGauge, enabledMetrics: [.watts])
        case "gradeAndWatts":
            return MenuBarConfig(iconStyle: .batteryGauge, enabledMetrics: [.grade, .watts], separator: .dot)
        case "iconOnly":
            return MenuBarConfig(iconStyle: .batteryGauge, enabledMetrics: [])
        default:
            return .standard
        }
    }

    public func encodedJSON() -> String {
        guard let data = try? JSONEncoder().encode(self),
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }

    // MARK: - Pure Readout Formatting

    public func formattedTokens(
        snapshot: ChargerSnapshot,
        score: ChargerScoreReport,
        intelligence: ChargingIntelligenceReport,
        powerPolicy: SystemPowerPolicy,
        peakTempC: Double?,
        fans: [SMCFanReading] = [],
        profileOverride: MenuBarStatusProfile? = nil
    ) -> [String] {
        let profile = profileOverride ?? activeProfile(isExternalConnected: snapshot.isExternalConnected)
        let dec = min(1, max(0, profile.wattsDecimals))
        let tagged = (profile.layoutStyle == .tagged)
        var tokens: [String] = []

        for metric in profile.enabledMetrics {
            switch metric {
            case .watts:
                let val: Double
                let showPlus: Bool
                let tag: String
                switch profile.powerMode {
                case .auto:
                    val = snapshot.isExternalConnected ? snapshot.liveInputWatts : -snapshot.liveSystemLoadWatts
                    showPlus = false
                    tag = snapshot.isExternalConnected ? "IN " : "OUT "
                case .netBattery:
                    val = snapshot.liveBatteryWatts
                    showPlus = true
                    tag = "BAT "
                case .dcIn:
                    val = snapshot.liveInputWatts
                    showPlus = false
                    tag = "DC "
                case .systemLoad:
                    val = snapshot.liveSystemLoadWatts
                    showPlus = false
                    tag = "SYS "
                }
                let fmt = showPlus ? "%+.\(dec)fW" : "%.\(dec)fW"
                let valueStr = String(format: fmt, val)
                tokens.append(tagged ? "\(tag)\(valueStr)" : valueStr)

            case .soc:
                tokens.append("\(snapshot.battery.socMacOS)%")

            case .timeRemaining:
                if let timeStr = Self.compactTimeText(snapshot: snapshot, intelligence: intelligence, policy: powerPolicy) {
                    tokens.append(timeStr)
                }

            case .voltageCurrent:
                if let v = snapshot.liveVbusVolts, let a = snapshot.liveIbusAmps {
                    tokens.append(String(format: "%.1fV/%.1fA", v, a))
                } else if let mv = snapshot.battery.voltageMv, let ma = snapshot.battery.instantAmperageMa ?? snapshot.battery.amperageMa {
                    tokens.append(String(format: "%.1fV/%.1fA", Double(mv) / 1000.0, abs(Double(ma)) / 1000.0))
                }

            case .temperature:
                if let temp = peakTempC ?? snapshot.battery.temperatureC {
                    tokens.append(String(format: "%.0f°C", temp))
                }

            case .grade:
                if snapshot.isExternalConnected {
                    tokens.append(tagged ? "GRD \(score.grade.rawValue)" : score.grade.rawValue)
                }

            case .fanRPM:
                if let maxRPM = fans.map(\.currentRPM).max(), maxRPM >= 100 {
                    tokens.append(String(format: "%.0fRPM", maxRPM))
                }
            }
        }
        return tokens
    }

    public func formattedText(
        snapshot: ChargerSnapshot,
        score: ChargerScoreReport,
        intelligence: ChargingIntelligenceReport,
        powerPolicy: SystemPowerPolicy,
        peakTempC: Double?,
        fans: [SMCFanReading] = [],
        profileOverride: MenuBarStatusProfile? = nil
    ) -> String {
        let profile = profileOverride ?? activeProfile(isExternalConnected: snapshot.isExternalConnected)
        return formattedTokens(
            snapshot: snapshot,
            score: score,
            intelligence: intelligence,
            powerPolicy: powerPolicy,
            peakTempC: peakTempC,
            fans: fans,
            profileOverride: profile
        ).joined(separator: profile.separator.delimiter)
    }

    public static func compactTimeText(
        snapshot: ChargerSnapshot,
        intelligence: ChargingIntelligenceReport,
        policy: SystemPowerPolicy
    ) -> String? {
        if snapshot.isExternalConnected {
            if snapshot.battery.socMacOS >= 100 { return "Full" }
            if let mins = snapshot.battery.avgTimeToFullMin ?? intelligence.eta.minutesTo100, mins > 0, mins < 6000 {
                return formatMinutes(mins)
            }
            return nil
        } else {
            if let mins = snapshot.battery.timeRemainingMin, mins > 0, mins < 6000 {
                return formatMinutes(mins)
            }
            if let txt = policy.pmsetTimeRemainingText, !txt.isEmpty {
                return txt
            }
            return nil
        }
    }

    private static func formatMinutes(_ mins: Int) -> String {
        let h = mins / 60
        let m = mins % 60
        if h > 0 {
            return String(format: "%d:%02d", h, m)
        }
        return "\(m)m"
    }
}
