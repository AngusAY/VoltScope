import AppIntents
import ChargerCore
import Foundation

/// MainActor bridge allowing macOS AppIntents (Apple Shortcuts) to interact with the live monitor.
@MainActor
final class VoltScopeIntentBridge {
    static let shared = VoltScopeIntentBridge()
    weak var monitor: PowerTelemetryMonitor?
    private init() {}
}

struct GetLivePowerIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Live Power Status"
    static let description = IntentDescription("Reads live DC-In, system load, battery flow, and SoC from VoltScope.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let snap: ChargerSnapshot = await MainActor.run {
            if let live = VoltScopeIntentBridge.shared.monitor?.snapshot {
                return live
            }
            return IOKitPowerReader().readSnapshot()
        }
        let source = snap.isExternalConnected
            ? String(format: "AC %.1f W", snap.liveInputWatts)
            : "Battery"
        let summary = String(
            format: "%@ · Sys %.1f W · Bat %+.1f W · SoC %d%%",
            source,
            snap.liveSystemLoadWatts,
            snap.liveBatteryWatts,
            snap.battery.socMacOS
        )
        return .result(value: summary)
    }
}

struct SetChargeLimitIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Charge Limit"
    static let description = IntentDescription("Sets VoltScope's Active Hardware Charge Limiter target percentage (requires Charge Limiter opt-in).")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Target Percentage", default: 80, inclusiveRange: (50, 95))
    var targetPercent: Int

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let msg: String = await MainActor.run {
            guard let monitor = VoltScopeIntentBridge.shared.monitor else {
                return "VoltScope is not running. Open VoltScope to apply hardware charge limits."
            }
            guard monitor.chargeLimiter.isOptInEnabled else {
                return "Charge Limiter is disabled. Enable it in VoltScope → Settings → Charge Limiter first."
            }
            let clamped = min(95, max(50, targetPercent))
            monitor.chargeLimiter.configuredTargetPct = clamped
            monitor.setChargeLimiterMode(.limit(
                targetPct: clamped,
                sailingDelta: monitor.chargeLimiter.configuredSailingDelta
            ))
            return "Set VoltScope charge limit to \(clamped)%."
        }
        return .result(value: msg)
    }
}

struct StartTopUpIntent: AppIntent {
    static let title: LocalizedStringResource = "Start 100% Top-Up"
    static let description = IntentDescription("Temporarily lifts VoltScope's charge limit to 100% and automatically restores it when full or unplugged.")
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let msg: String = await MainActor.run {
            guard let monitor = VoltScopeIntentBridge.shared.monitor else {
                return "VoltScope is not running. Open VoltScope to start a 100% top-up."
            }
            guard monitor.chargeLimiter.isOptInEnabled else {
                return "Charge Limiter is disabled. Enable it in VoltScope → Settings → Charge Limiter first."
            }
            monitor.setChargeLimiterMode(.topUpTo100)
            return "Started 100% Top-Up. Previous charge limit will restore automatically when full or unplugged."
        }
        return .result(value: msg)
    }
}

struct VoltScopeShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetLivePowerIntent(),
            phrases: [
                "Get live power in \(.applicationName)",
                "Check charger status with \(.applicationName)"
            ],
            shortTitle: "Live Power Status",
            systemImageName: "bolt.fill"
        )
        AppShortcut(
            intent: SetChargeLimitIntent(),
            phrases: [
                "Set charge limit in \(.applicationName)"
            ],
            shortTitle: "Set Charge Limit",
            systemImageName: "bolt.shield"
        )
        AppShortcut(
            intent: StartTopUpIntent(),
            phrases: [
                "Top up battery in \(.applicationName)",
                "Charge to 100 percent with \(.applicationName)"
            ],
            shortTitle: "Top Up to 100%",
            systemImageName: "battery.100.bolt"
        )
    }
}
