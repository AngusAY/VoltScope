import Foundation
import Observation

// MARK: - Charge Limiter Models & Pure State Machine

public enum ChargeLimiterMode: Sendable, Codable, Hashable {
    case off
    case limit(targetPct: Int, sailingDelta: Int)
    case paused
    case topUpTo100
    case forceDischarge(targetPct: Int)

    public var displayName: String {
        switch self {
        case .off: return L10n.tr("Off (macOS Default)")
        case .limit(let target, let delta):
            return delta > 0
                ? L10n.tr("%d%% Cap (Sailing %d–%d%%)", target, max(20, target - delta), target)
                : L10n.tr("%d%% Cap", target)
        case .paused: return L10n.tr("Charging Paused")
        case .topUpTo100: return L10n.tr("Top Up to 100%")
        case .forceDischarge(let target): return L10n.tr("Force Discharge to %d%%", target)
        }
    }
}

public enum ChargeLimiterAction: String, Sendable, Codable, Hashable {
    case none
    case enableChargeInhibit
    case disableChargeInhibit
    case enableForceDischarge
    case disableForceDischarge
    case resetAll
}

public struct ChargeLimiterEvaluation: Sendable, Codable, Hashable {
    public let action: ChargeLimiterAction
    public let nextInhibitingState: Bool
    public let nextForceDischargingState: Bool
    public let reason: String
}

/// Pure, unit-testable state machine + helper bridge for Active Hardware Charge Limiting.
@Observable
public final class ChargeLimiterController: @unchecked Sendable {
    private static let persistedModeKey = "chargeLimiterPersistedMode"
    private static let targetPctKey = "chargeLimiterTargetPct"
    private static let sailingDeltaKey = "chargeLimiterSailingDelta"
    private static let dischargeTargetKey = "chargeLimiterDischargeTargetPct"
    private static let magSafeLEDKey = "chargeLimiterMagSafeLED"

    private let defaults: UserDefaults?
    private let smcClient: AppleSMCClient

    public var isOptInEnabled: Bool
    public var mode: ChargeLimiterMode {
        didSet { persistMode() }
    }
    /// Remembered limit/paused mode to automatically restore after a 1-click Top-Up to 100% completes or unplugs.
    public private(set) var preTopUpMode: ChargeLimiterMode?
    public var configuredTargetPct: Int = 80 {
        didSet {
            let clamped = min(95, max(50, configuredTargetPct))
            if clamped != configuredTargetPct { configuredTargetPct = clamped; return }
            defaults?.set(clamped, forKey: Self.targetPctKey)
        }
    }
    public var configuredSailingDelta: Int = 5 {
        didSet {
            let clamped = min(15, max(0, configuredSailingDelta))
            if clamped != configuredSailingDelta { configuredSailingDelta = clamped; return }
            defaults?.set(clamped, forKey: Self.sailingDeltaKey)
        }
    }
    public var configuredDischargeTargetPct: Int = 60 {
        didSet {
            let clamped = min(95, max(20, configuredDischargeTargetPct))
            if clamped != configuredDischargeTargetPct { configuredDischargeTargetPct = clamped; return }
            defaults?.set(clamped, forKey: Self.dischargeTargetKey)
        }
    }
    public var magSafeLEDMode: AppleSMCClient.MagSafeLEDMode = .auto {
        didSet { defaults?.set(magSafeLEDMode.rawValue, forKey: Self.magSafeLEDKey) }
    }
    public var restoreNormalOnQuit: Bool
    public var heatProtection: HeatProtectionConfig = HeatProtectionConfig()
    public private(set) var isCurrentlyInhibiting: Bool = false
    public private(set) var isCurrentlyForceDischarging: Bool = false
    public private(set) var isHeatProtectionTriggered: Bool = false
    public private(set) var isInhibitedByHeatProtection: Bool = false
    public private(set) var isHelperBusy: Bool = false
    public private(set) var autoActionSuspendedReason: String?
    public private(set) var lastProbe: SMCChargeControlCapabilities?
    public private(set) var lastStatusMessage: String = L10n.tr("Disabled (Read-Only Mode)")
    public private(set) var daemonStatusText: String = SMCHelperXPCClient.statusDescription

    public var hasActiveHardwareOverride: Bool {
        isCurrentlyInhibiting || isCurrentlyForceDischarging
    }

    public var isDaemonEnabled: Bool {
        SMCHelperXPCClient.isEnabled
    }

    public func refreshDaemonStatus() {
        daemonStatusText = SMCHelperXPCClient.statusDescription
    }

    public func setDaemonInstalled(_ enabled: Bool) -> String? {
        let err = enabled ? SMCHelperXPCClient.registerDaemon() : SMCHelperXPCClient.unregisterDaemon()
        refreshDaemonStatus()
        if let err {
            lastStatusMessage = "Daemon error: \(err)"
        } else {
            lastStatusMessage = enabled ? daemonStatusText : "Background SMC daemon unregistered."
        }
        return err
    }

    public func clearAutoActionSuspension() {
        autoActionSuspendedReason = nil
    }

    public func suspendAutoActions(reason: String) {
        autoActionSuspendedReason = reason
    }

    public static func decodeCapabilitiesJSON(_ data: Data) -> SMCChargeControlCapabilities? {
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        if let decoded = try? isoDecoder.decode(SMCChargeControlCapabilities.self, from: data) {
            return decoded
        }
        return try? JSONDecoder().decode(SMCChargeControlCapabilities.self, from: data)
    }

    public init(
        isOptInEnabled: Bool = false,
        mode: ChargeLimiterMode? = nil,
        restoreNormalOnQuit: Bool = true,
        defaults: UserDefaults? = .standard,
        smcClient: AppleSMCClient = .shared
    ) {
        self.defaults = defaults
        self.smcClient = smcClient
        self.isOptInEnabled = isOptInEnabled
        self.restoreNormalOnQuit = restoreNormalOnQuit

        if let defaults {
            let savedTarget = defaults.integer(forKey: Self.targetPctKey)
            if (50...95).contains(savedTarget) { self.configuredTargetPct = savedTarget }
            if defaults.object(forKey: Self.sailingDeltaKey) != nil {
                self.configuredSailingDelta = min(15, max(0, defaults.integer(forKey: Self.sailingDeltaKey)))
            }
            let savedDischarge = defaults.integer(forKey: Self.dischargeTargetKey)
            if (20...95).contains(savedDischarge) { self.configuredDischargeTargetPct = savedDischarge }
            if let ledRaw = defaults.string(forKey: Self.magSafeLEDKey),
               let led = AppleSMCClient.MagSafeLEDMode(rawValue: ledRaw) {
                self.magSafeLEDMode = led
            }
        }

        if let explicitMode = mode {
            self.mode = explicitMode
        } else if let data = defaults?.data(forKey: Self.persistedModeKey),
                  let restored = try? JSONDecoder().decode(ChargeLimiterMode.self, from: data) {
            self.mode = restored
        } else {
            self.mode = .off
        }
    }

    private func persistMode() {
        guard let defaults, let data = try? JSONEncoder().encode(mode) else { return }
        defaults.set(data, forKey: Self.persistedModeKey)
    }

    /// Reconciles in-memory hardware override flags against live SMC/IOKit readings so relaunches
    /// reflect active CHIE or charge-inhibit overrides instead of assuming a clean state.
    public func reconcileWithHardware(snapshot: ChargerSnapshot) {
        guard !isHelperBusy else { return }
        if let chie = snapshot.smcSensors.chieRaw {
            let hwForceDischarging = (chie != 0)
            if hwForceDischarging != isCurrentlyForceDischarging {
                isCurrentlyForceDischarging = hwForceDischarging
                if hwForceDischarging && mode == .off {
                    lastStatusMessage = "Detected active SMC CHIE override (0x\(String(format: "%02X", chie))) from previous session."
                }
            }
        }
        if snapshot.isExternalConnected {
            let hwInhibited = snapshot.chargerHealth.chargerInhibitReason != 0
            if hwInhibited && !isCurrentlyInhibiting {
                isCurrentlyInhibiting = true
                if mode == .off {
                    lastStatusMessage = "Detected active SMC charge inhibit from previous session."
                }
            } else if !hwInhibited && snapshot.isCharging && isCurrentlyInhibiting {
                isCurrentlyInhibiting = false
                isInhibitedByHeatProtection = false
            }
        }
    }

    /// Evaluates desired hardware action given current SoC, temperature, and override state (pure logic for unit tests).
    public static func evaluateTransition(
        mode: ChargeLimiterMode,
        currentSoc: Int,
        isExternalConnected: Bool,
        currentlyInhibiting: Bool,
        currentlyForceDischarging: Bool,
        batteryTempC: Double? = nil,
        heatProtection: HeatProtectionConfig = HeatProtectionConfig(),
        inhibitedByHeatProtection: Bool = false
    ) -> ChargeLimiterEvaluation {
        // Heat Protection takes safety precedence while plugged in
        if heatProtection.enabled, isExternalConnected, let temp = batteryTempC {
            if temp >= heatProtection.pauseTempC && !currentlyInhibiting {
                return ChargeLimiterEvaluation(
                    action: .enableChargeInhibit,
                    nextInhibitingState: true,
                    nextForceDischargingState: false,
                    reason: String(format: "Heat Protection triggered (%.1f°C ≥ %.1f°C) — pausing charge.", temp, heatProtection.pauseTempC)
                )
            }
            if temp > heatProtection.resumeTempC && currentlyInhibiting {
                return ChargeLimiterEvaluation(
                    action: .none,
                    nextInhibitingState: true,
                    nextForceDischargingState: false,
                    reason: String(format: "Heat Protection holding (%.1f°C; resumes ≤ %.1f°C).", temp, heatProtection.resumeTempC)
                )
            }
            // If we paused purely because of heat and have now cooled below resumeTempC,
            // resume charging if the configured mode does not require inhibition.
            if inhibitedByHeatProtection && currentlyInhibiting && temp <= heatProtection.resumeTempC {
                switch mode {
                case .limit(let targetPct, _) where currentSoc < min(100, max(40, targetPct)):
                    return ChargeLimiterEvaluation(
                        action: .disableChargeInhibit,
                        nextInhibitingState: false,
                        nextForceDischargingState: false,
                        reason: String(format: "Battery cooled to %.1f°C (≤ %.1f°C) — resuming charge.", temp, heatProtection.resumeTempC)
                    )
                default:
                    break
                }
            }
        }
        switch mode {
        case .off, .topUpTo100:
            if currentlyInhibiting || currentlyForceDischarging {
                return ChargeLimiterEvaluation(
                    action: .resetAll,
                    nextInhibitingState: false,
                    nextForceDischargingState: false,
                    reason: mode == .topUpTo100 ? "Top-up to 100% requested — normal charging restored." : "Limiter turned off — normal charging restored."
                )
            }
            return ChargeLimiterEvaluation(
                action: .none,
                nextInhibitingState: false,
                nextForceDischargingState: false,
                reason: "Normal macOS charging."
            )

        case .paused:
            guard isExternalConnected else {
                return ChargeLimiterEvaluation(action: .none, nextInhibitingState: currentlyInhibiting, nextForceDischargingState: false, reason: "Unplugged.")
            }
            if !currentlyInhibiting {
                return ChargeLimiterEvaluation(
                    action: .enableChargeInhibit,
                    nextInhibitingState: true,
                    nextForceDischargingState: false,
                    reason: "Charging manually paused."
                )
            }
            return ChargeLimiterEvaluation(action: .none, nextInhibitingState: true, nextForceDischargingState: false, reason: "Charging remains paused.")

        case .limit(let targetPct, let sailingDelta):
            let clampedTarget = min(100, max(40, targetPct))
            let resumePct = max(20, clampedTarget - max(0, sailingDelta))
            if currentlyForceDischarging {
                return ChargeLimiterEvaluation(
                    action: .disableForceDischarge,
                    nextInhibitingState: currentlyInhibiting,
                    nextForceDischargingState: false,
                    reason: "Exiting force discharge to enter limit mode."
                )
            }
            if !currentlyInhibiting && currentSoc >= clampedTarget {
                return ChargeLimiterEvaluation(
                    action: .enableChargeInhibit,
                    nextInhibitingState: true,
                    nextForceDischargingState: false,
                    reason: "Reached \(clampedTarget)% cap — inhibiting charging."
                )
            }
            if currentlyInhibiting && currentSoc <= resumePct {
                return ChargeLimiterEvaluation(
                    action: .disableChargeInhibit,
                    nextInhibitingState: false,
                    nextForceDischargingState: false,
                    reason: "Dropped to \(currentSoc)% (≤ \(resumePct)% sailing floor) — resuming charge."
                )
            }
            return ChargeLimiterEvaluation(
                action: .none,
                nextInhibitingState: currentlyInhibiting,
                nextForceDischargingState: false,
                reason: currentlyInhibiting
                    ? "Holding at \(currentSoc)% (sailing floor \(resumePct)%)."
                    : "Charging toward \(clampedTarget)% cap (\(currentSoc)%)."
            )

        case .forceDischarge(let targetPct):
            let clampedTarget = min(95, max(20, targetPct))
            if !currentlyForceDischarging && currentSoc > clampedTarget && isExternalConnected {
                return ChargeLimiterEvaluation(
                    action: .enableForceDischarge,
                    nextInhibitingState: false,
                    nextForceDischargingState: true,
                    reason: "Force discharging via CHIE toward \(clampedTarget)%."
                )
            }
            if currentlyForceDischarging && currentSoc <= clampedTarget {
                return ChargeLimiterEvaluation(
                    action: .disableForceDischarge,
                    nextInhibitingState: false,
                    nextForceDischargingState: false,
                    reason: "Reached \(clampedTarget)% — stopping force discharge."
                )
            }
            return ChargeLimiterEvaluation(
                action: .none,
                nextInhibitingState: currentlyInhibiting,
                nextForceDischargingState: currentlyForceDischarging,
                reason: currentlyForceDischarging ? "Force discharging (\(currentSoc)% → \(clampedTarget)%)." : "At or below discharge target."
            )
        }
    }

    public func startTopUpTo100() {
        switch mode {
        case .limit, .paused:
            preTopUpMode = mode
        case .off, .topUpTo100, .forceDischarge:
            break
        }
        mode = .topUpTo100
    }

    /// Automatically restores the prior charge limit once a 1-click Top-Up reaches 100% or the charger unplugs.
    @discardableResult
    public func checkTopUpAutoRestore(snapshot: ChargerSnapshot) -> ChargeLimiterMode? {
        guard mode == .topUpTo100, let saved = preTopUpMode else { return nil }
        if snapshot.battery.socMacOS >= 100 || !snapshot.isExternalConnected {
            preTopUpMode = nil
            mode = saved
            return saved
        }
        return nil
    }

    public func evaluate(snapshot: ChargerSnapshot) -> ChargeLimiterEvaluation {
        let peakTemp = snapshot.smcSensors.batteryTempsC.max() ?? snapshot.battery.temperatureC
        let effectiveHeat = isOptInEnabled ? heatProtection : HeatProtectionConfig(enabled: false)
        let eval = Self.evaluateTransition(
            mode: isOptInEnabled ? mode : .off,
            currentSoc: snapshot.battery.socMacOS,
            isExternalConnected: snapshot.isExternalConnected,
            currentlyInhibiting: isCurrentlyInhibiting,
            currentlyForceDischarging: isCurrentlyForceDischarging,
            batteryTempC: peakTemp,
            heatProtection: effectiveHeat,
            inhibitedByHeatProtection: isInhibitedByHeatProtection
        )
        isHeatProtectionTriggered = effectiveHeat.enabled && (peakTemp ?? 0) >= effectiveHeat.pauseTempC
        return eval
    }

    // MARK: - Helper Binary Location & Execution

    public static func locateHelperBinary() -> URL? {
        let fm = FileManager.default
        // 1. Inside VoltScope.app/Contents/Helpers/voltscope-smc
        if let bundleHelpers = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/voltscope-smc") as URL?,
           fm.isExecutableFile(atPath: bundleHelpers.path) {
            return bundleHelpers
        }
        // 2. Sibling binary (SwiftPM .build/debug or .build/release)
        let sibling = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("voltscope-smc")
        if let sibling, fm.isExecutableFile(atPath: sibling.path) {
            return sibling
        }
        return nil
    }

    /// Executes helper arguments via XPC daemon when available, otherwise via local binary / osascript.
    private static func executeHelper(
        args: [String],
        privileged: Bool
    ) -> (exitCode: Int32, stdout: String, stderr: String)? {
        if privileged, let xpc = SMCHelperXPCClient.executeIfAvailable(args: args) {
            return xpc
        }
        guard let helper = locateHelperBinary() else {
            return nil
        }
        return runHelperCommand(helper: helper, args: args, privileged: privileged)
    }

    /// Runs `voltscope-smc probe --json` (uses XPC daemon when enabled, else admin prompt if `privileged`).
    public func probeHelper(privileged: Bool) -> SMCChargeControlCapabilities {
        if !privileged {
            let caps = smcClient.probeChargeControlCapabilities()
            lastProbe = caps
            lastStatusMessage = caps.summary
            return caps
        }
        guard let result = Self.executeHelper(args: ["probe", "--json"], privileged: true) else {
            let fallback = smcClient.probeChargeControlCapabilities()
            lastProbe = fallback
            lastStatusMessage = "Helper binary not found; showing unprivileged probe."
            return fallback
        }
        return finishProbe(result: result, fallback: smcClient.probeChargeControlCapabilities())
    }

    /// Non-blocking async probe suitable for SwiftUI callers (never freezes the main thread).
    @MainActor
    public func probeHelperAsync(privileged: Bool) async -> SMCChargeControlCapabilities {
        guard !isHelperBusy else {
            return lastProbe ?? smcClient.probeChargeControlCapabilities()
        }
        isHelperBusy = true
        defer { isHelperBusy = false }

        let client = self.smcClient
        if !privileged {
            let caps = await Task.detached(priority: .userInitiated) {
                client.probeChargeControlCapabilities()
            }.value
            lastProbe = caps
            lastStatusMessage = caps.summary
            return caps
        }

        let result = await Task.detached(priority: .userInitiated) {
            Self.executeHelper(args: ["probe", "--json"], privileged: true)
        }.value
        let fallback = await Task.detached(priority: .userInitiated) {
            client.probeChargeControlCapabilities()
        }.value
        guard let result else {
            lastProbe = fallback
            lastStatusMessage = "Helper binary not found; showing unprivileged probe."
            return fallback
        }
        return finishProbe(result: result, fallback: fallback)
    }

    private func finishProbe(
        result: (exitCode: Int32, stdout: String, stderr: String),
        fallback: SMCChargeControlCapabilities
    ) -> SMCChargeControlCapabilities {
        if let data = result.stdout.data(using: .utf8),
           let decoded = Self.decodeCapabilitiesJSON(data) {
            lastProbe = decoded
            lastStatusMessage = decoded.summary
            return decoded
        }
        lastProbe = fallback
        lastStatusMessage = result.stderr.isEmpty ? "Privileged probe cancelled or failed." : result.stderr
        return fallback
    }

    /// Executes Emergency Reset SMC Charging (`voltscope-smc reset`).
    @discardableResult
    public func emergencyResetSMC(privileged: Bool = true) -> (ok: Bool, message: String) {
        mode = .off
        autoActionSuspendedReason = nil
        if let res = Self.executeHelper(args: ["reset"], privileged: privileged) {
            return finishReset(res: res)
        }
        let keys = smcClient.resetAllChargeOverrides()
        return finishLocalReset(keys: keys)
    }

    /// Safe quit-time SMC reset: uses zero-prompt XPC daemon first, then tries local reset, and falls back to privileged reset only when overrides remain active.
    @discardableResult
    public func emergencyResetOnTerminate() -> (ok: Bool, message: String) {
        if let res = SMCHelperXPCClient.executeIfAvailable(args: ["reset"], timeoutSec: 2.5), res.exitCode == 0 {
            mode = .off
            isCurrentlyInhibiting = false
            isCurrentlyForceDischarging = false
            isInhibitedByHeatProtection = false
            lastStatusMessage = res.stdout.isEmpty ? "SMC charging reset via daemon." : res.stdout
            return (true, lastStatusMessage)
        }
        let localKeys = smcClient.resetAllChargeOverrides()
        if !localKeys.isEmpty {
            mode = .off
            isCurrentlyInhibiting = false
            isCurrentlyForceDischarging = false
            isInhibitedByHeatProtection = false
            return (true, "Reset: \(localKeys.joined(separator: ", "))")
        }
        // Avoid blocking macOS app termination/logout with an interactive osascript admin prompt.
        return emergencyResetSMC(privileged: false)
    }

    @MainActor
    @discardableResult
    public func emergencyResetSMCAsync(privileged: Bool = true) async -> (ok: Bool, message: String) {
        mode = .off
        autoActionSuspendedReason = nil
        isHelperBusy = true
        defer { isHelperBusy = false }

        let res = await Task.detached(priority: .userInitiated) {
            Self.executeHelper(args: ["reset"], privileged: privileged)
        }.value
        if let res {
            return finishReset(res: res)
        }
        let client = self.smcClient
        let keys = await Task.detached(priority: .userInitiated) {
            client.resetAllChargeOverrides()
        }.value
        return finishLocalReset(keys: keys)
    }

    private func finishReset(res: (exitCode: Int32, stdout: String, stderr: String)) -> (ok: Bool, message: String) {
        if res.exitCode == 0 {
            isCurrentlyInhibiting = false
            isCurrentlyForceDischarging = false
            isInhibitedByHeatProtection = false
        }
        lastStatusMessage = res.exitCode == 0
            ? (res.stdout.isEmpty ? "SMC charging reset to normal." : res.stdout)
            : (res.stderr.isEmpty ? "SMC reset failed (exit \(res.exitCode))." : res.stderr)
        return (res.exitCode == 0, lastStatusMessage)
    }

    private func finishLocalReset(keys: [String]) -> (ok: Bool, message: String) {
        if !keys.isEmpty {
            isCurrentlyInhibiting = false
            isCurrentlyForceDischarging = false
            isInhibitedByHeatProtection = false
        }
        let msg = keys.isEmpty ? "Reset attempted locally (no writable keys without root)." : "Reset: \(keys.joined(separator: ", "))"
        lastStatusMessage = msg
        return (!keys.isEmpty, msg)
    }

    @MainActor
    @discardableResult
    public func setMagSafeLEDAsync(_ ledMode: AppleSMCClient.MagSafeLEDMode, privileged: Bool = true) async -> (ok: Bool, message: String) {
        guard !isHelperBusy else { return (false, "SMC helper is busy.") }
        isHelperBusy = true
        defer { isHelperBusy = false }

        let args = ["magsafe-led", ledMode.rawValue]
        let maybeRes = await Task.detached(priority: .userInitiated) {
            Self.executeHelper(args: args, privileged: privileged)
        }.value
        guard let res = maybeRes else {
            lastStatusMessage = "voltscope-smc helper binary not found."
            return (false, lastStatusMessage)
        }
        if res.exitCode == 0 { magSafeLEDMode = ledMode }
        lastStatusMessage = res.exitCode == 0
            ? (res.stdout.isEmpty ? "MagSafe LED set to \(ledMode.rawValue)." : res.stdout)
            : (res.stderr.isEmpty ? "MagSafe LED write failed (exit \(res.exitCode))." : res.stderr)
        return (res.exitCode == 0, lastStatusMessage)
    }

    @discardableResult
    public func applyAction(_ action: ChargeLimiterAction, privileged: Bool = true) -> (ok: Bool, message: String) {
        guard action != .none else { return (true, "No change needed.") }
        let args = helperArgs(for: action)
        guard let res = Self.executeHelper(args: args, privileged: privileged) else {
            lastStatusMessage = "voltscope-smc helper binary not found."
            return (false, lastStatusMessage)
        }
        return finalizeActionResult(action: action, res: res)
    }

    @MainActor
    @discardableResult
    public func applyActionAsync(_ action: ChargeLimiterAction, privileged: Bool = true) async -> (ok: Bool, message: String) {
        guard action != .none else { return (true, "No change needed.") }
        guard !isHelperBusy else { return (false, "SMC helper is busy.") }
        isHelperBusy = true
        defer { isHelperBusy = false }

        let args = helperArgs(for: action)
        let maybeRes = await Task.detached(priority: .userInitiated) {
            Self.executeHelper(args: args, privileged: privileged)
        }.value
        guard let res = maybeRes else {
            lastStatusMessage = "voltscope-smc helper binary not found."
            return (false, lastStatusMessage)
        }
        return finalizeActionResult(action: action, res: res)
    }

    private func helperArgs(for action: ChargeLimiterAction) -> [String] {
        switch action {
        case .none: return []
        case .enableChargeInhibit:
            if case .limit(let targetPct, _) = mode {
                return ["inhibit", "on", "--target", "\(targetPct)"]
            }
            return ["inhibit", "on", "--target", "\(configuredTargetPct)"]
        case .disableChargeInhibit: return ["inhibit", "off"]
        case .enableForceDischarge: return ["discharge", "on"]
        case .disableForceDischarge: return ["discharge", "off"]
        case .resetAll: return ["reset"]
        }
    }

    private func finalizeActionResult(
        action: ChargeLimiterAction,
        res: (exitCode: Int32, stdout: String, stderr: String)
    ) -> (ok: Bool, message: String) {
        if res.exitCode == 0 {
            switch action {
            case .enableChargeInhibit:
                isCurrentlyInhibiting = true
                isInhibitedByHeatProtection = isHeatProtectionTriggered
            case .disableChargeInhibit:
                isCurrentlyInhibiting = false
                isInhibitedByHeatProtection = false
            case .enableForceDischarge:
                isCurrentlyForceDischarging = true
            case .disableForceDischarge:
                isCurrentlyForceDischarging = false
            case .resetAll:
                isCurrentlyInhibiting = false
                isCurrentlyForceDischarging = false
                isInhibitedByHeatProtection = false
            case .none: break
            }
            autoActionSuspendedReason = nil
            lastStatusMessage = res.stdout.isEmpty ? "Applied \(action.rawValue)." : res.stdout
            return (true, lastStatusMessage)
        } else {
            let errText = res.stderr.isEmpty ? "SMC write failed (exit \(res.exitCode))." : res.stderr
            lastStatusMessage = errText
            return (false, errText)
        }
    }

    private static func runHelperCommand(helper: URL, args: [String], privileged: Bool) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        if privileged {
            // Pass executable and arguments via AppleScript argv + `quoted form of`
            // so paths containing apostrophes, quotes, or backslashes cannot break or inject AppleScript.
            let script = """
            on run argv
                set cmd to ""
                repeat with a in argv
                    set cmd to cmd & (quoted form of (a as text)) & " "
                end repeat
                do shell script cmd with administrator privileges
            end run
            """
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script, "--", helper.path] + args
        } else {
            proc.executableURL = helper
            proc.arguments = args
        }

        do {
            try proc.run()
        } catch {
            return (-1, "", error.localizedDescription)
        }

        // Drain stdout & stderr concurrently BEFORE waitUntilExit to prevent pipe buffer deadlocks.
        final class DataBox: @unchecked Sendable {
            var data = Data()
        }
        let outBox = DataBox()
        let errBox = DataBox()
        let group = DispatchGroup()
        let q = DispatchQueue.global(qos: .userInitiated)

        group.enter()
        q.async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        q.async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        proc.waitUntilExit()
        group.wait()

        let stdout = String(data: outBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stderr = String(data: errBox.data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (proc.terminationStatus, stdout, stderr)
    }
}
