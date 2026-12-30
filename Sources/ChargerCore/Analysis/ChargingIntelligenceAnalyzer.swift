import Foundation

// MARK: - Charging Intelligence Models

public enum ChargingPhase: String, Sendable, Codable {
    case discharging = "Discharging"
    case idleOnAC = "On AC (Hold / Idle)"
    case fastCC = "Constant Current (Fast CC)"
    case taperCV = "Constant Voltage (CV Taper)"
    case trickleTopOff = "Trickle / Top-Off"
    case pausedOrLimited = "Paused / Charge Limited"

    public var localizedLabel: String {
        L10n.tr(rawValue)
    }
}

public struct BottleneckDiagnosis: Sendable, Codable, Hashable {
    public let title: String
    public let detail: String
    public let severity: String // "ok", "info", "warning", "critical"
    public let limitingFactor: String

    public var localizedLimitingFactor: String {
        L10n.tr(limitingFactor)
    }
}

public struct ChargeTimeEstimate: Sendable, Codable, Hashable {
    public let minutesTo50: Int?
    public let minutesTo80: Int?
    public let minutesTo100: Int?
    public let isDrainingWhilePlugged: Bool
    public let netBatteryWatts: Double
}

public struct SessionEnergyStats: Sendable, Codable, Hashable {
    public let durationSeconds: Double
    public let wallInputWh: Double
    public let batteryStoredWh: Double
    public let wasteHeatWh: Double
    public let isWasteHeatEstimated: Bool
    public let estimatedCost: Double
    public let costCurrencySymbol: String

    public init(
        durationSeconds: Double,
        wallInputWh: Double,
        batteryStoredWh: Double,
        wasteHeatWh: Double,
        isWasteHeatEstimated: Bool = false,
        estimatedCost: Double,
        costCurrencySymbol: String
    ) {
        self.durationSeconds = durationSeconds
        self.wallInputWh = wallInputWh
        self.batteryStoredWh = batteryStoredWh
        self.wasteHeatWh = wasteHeatWh
        self.isWasteHeatEstimated = isWasteHeatEstimated
        self.estimatedCost = estimatedCost
        self.costCurrencySymbol = costCurrencySymbol
    }
}

public struct BatteryRuntimeProfile: Sendable, Codable, Hashable {
    public let remainingWh: Double
    public let currentLoadWatts: Double
    public let currentLoadMinutes: Int?
    public let lightLoadWatts: Double
    public let lightLoadMinutes: Int
    public let heavyLoadWatts: Double
    public let heavyLoadMinutes: Int

    public init(
        remainingWh: Double,
        currentLoadWatts: Double,
        currentLoadMinutes: Int?,
        lightLoadWatts: Double = 6.0,
        lightLoadMinutes: Int,
        heavyLoadWatts: Double = 25.0,
        heavyLoadMinutes: Int
    ) {
        self.remainingWh = remainingWh
        self.currentLoadWatts = currentLoadWatts
        self.currentLoadMinutes = currentLoadMinutes
        self.lightLoadWatts = lightLoadWatts
        self.lightLoadMinutes = lightLoadMinutes
        self.heavyLoadWatts = heavyLoadWatts
        self.heavyLoadMinutes = heavyLoadMinutes
    }
}

public struct ChargingIntelligenceReport: Sendable, Codable, Hashable {
    public let bottleneck: BottleneckDiagnosis
    public let phase: ChargingPhase
    public let currentCRate: Double
    public let idealCRate: Double?
    public let eta: ChargeTimeEstimate
    public let runtimeProfile: BatteryRuntimeProfile?
    public let energy: SessionEnergyStats
    public let hadPriorThermalLimiting: Bool

    public init(
        bottleneck: BottleneckDiagnosis,
        phase: ChargingPhase,
        currentCRate: Double,
        idealCRate: Double?,
        eta: ChargeTimeEstimate,
        runtimeProfile: BatteryRuntimeProfile? = nil,
        energy: SessionEnergyStats,
        hadPriorThermalLimiting: Bool = false
    ) {
        self.bottleneck = bottleneck
        self.phase = phase
        self.currentCRate = currentCRate
        self.idealCRate = idealCRate
        self.eta = eta
        self.runtimeProfile = runtimeProfile
        self.energy = energy
        self.hadPriorThermalLimiting = hadPriorThermalLimiting
    }
}

// MARK: - Analyzer

public final class ChargingIntelligenceAnalyzer: @unchecked Sendable {
    private var sessionStart: Date?
    private var lastSampleTime: Date?
    private var wallInputWh: Double = 0
    private var batteryStoredWh: Double = 0
    private var wasteHeatWh: Double = 0
    private var usedFallbackEfficiencyEstimate: Bool = false
    private var previousThermallyLimitedSec: Int?

    public init() {}

    public func resetSession() {
        sessionStart = nil
        lastSampleTime = nil
        wallInputWh = 0
        batteryStoredWh = 0
        wasteHeatWh = 0
        usedFallbackEfficiencyEstimate = false
        previousThermallyLimitedSec = nil
    }

    public func analyze(
        snapshot: ChargerSnapshot,
        electricityRatePerKWh: Double = 0.18,
        currencySymbol: String = "$"
    ) -> ChargingIntelligenceReport {
        integrateEnergy(snapshot: snapshot)

        let curThermalSec = snapshot.chargerHealth.timeChargingThermallyLimitedSec
        let isActivelyThermallyThrottled: Bool
        if let prevThermal = previousThermallyLimitedSec {
            isActivelyThermallyThrottled = curThermalSec > prevThermal
                || snapshot.thermalPressure == .serious
                || snapshot.thermalPressure == .critical
        } else {
            isActivelyThermallyThrottled = snapshot.thermalPressure == .serious
                || snapshot.thermalPressure == .critical
        }
        let hadPriorThermal = !isActivelyThermallyThrottled && curThermalSec > 0
        if snapshot.isExternalConnected {
            previousThermallyLimitedSec = curThermalSec
        }

        let batW = snapshot.liveBatteryWatts
        let inW = snapshot.liveInputWatts
        let sysW = snapshot.liveSystemLoadWatts
        let soc = snapshot.battery.socMacOS
        let fullWh = max(10.0, snapshot.battery.fullPackWh)
        let cRate = batW / fullWh
        let maxCellMv = snapshot.battery.banks.compactMap(\.cellVoltageMv).max() ?? 0
        let idealC = snapshot.battery.idealCRate

        // Phase classification combining SoC, actual C-rate taper, and cell voltage
        let phase: ChargingPhase
        if !snapshot.isExternalConnected {
            phase = .discharging
        } else if snapshot.chargerHealth.chargerInhibitReason != 0 || (snapshot.smcSensors.chieRaw ?? 0) != 0 {
            phase = .pausedOrLimited
        } else if batW < -0.5 {
            phase = .discharging
        } else if (!snapshot.isCharging && !snapshot.isPowerTelemetrySettling) || abs(batW) < 0.8 {
            phase = .idleOnAC
        } else if soc >= 95 || (soc >= 90 && cRate < 0.15) {
            phase = .trickleTopOff
        } else if soc >= 78
            || (maxCellMv >= 4180 && cRate < 0.35 && soc >= 68)
            || (idealC != nil && idealC! >= 0.4 && cRate < idealC! * 0.45 && soc >= 70) {
            phase = .taperCV
        } else {
            phase = .fastCC
        }

        let bottleneck = diagnoseBottleneck(
            snapshot: snapshot,
            phase: phase,
            inW: inW,
            sysW: sysW,
            batW: batW,
            isActivelyThermallyThrottled: isActivelyThermallyThrottled
        )
        let eta = estimateChargeTimes(snapshot: snapshot, batW: batW, fullWh: fullWh)
        let runtimeProfile = estimateBatteryRuntime(snapshot: snapshot, sysW: sysW, batW: batW, fullWh: fullWh)

        let dur = sessionStart.map { snapshot.timestamp.timeIntervalSince($0) } ?? 0
        let cost = (wallInputWh / 1000.0) * max(0, electricityRatePerKWh)
        let energy = SessionEnergyStats(
            durationSeconds: max(0, dur),
            wallInputWh: wallInputWh,
            batteryStoredWh: batteryStoredWh,
            wasteHeatWh: wasteHeatWh,
            isWasteHeatEstimated: usedFallbackEfficiencyEstimate,
            estimatedCost: cost,
            costCurrencySymbol: currencySymbol
        )

        return ChargingIntelligenceReport(
            bottleneck: bottleneck,
            phase: phase,
            currentCRate: cRate,
            idealCRate: snapshot.battery.idealCRate,
            eta: eta,
            runtimeProfile: runtimeProfile,
            energy: energy,
            hadPriorThermalLimiting: hadPriorThermal
        )
    }

    private func integrateEnergy(snapshot: ChargerSnapshot) {
        guard snapshot.isExternalConnected else {
            resetSession()
            return
        }
        if sessionStart == nil {
            sessionStart = snapshot.timestamp
            lastSampleTime = snapshot.timestamp
            return
        }
        guard let prev = lastSampleTime else {
            lastSampleTime = snapshot.timestamp
            return
        }
        let dtSec = snapshot.timestamp.timeIntervalSince(prev)
        lastSampleTime = snapshot.timestamp
        guard dtSec > 0 && dtSec < 30 else { return }

        let dtHours = dtSec / 3600.0
        let inW = max(0, snapshot.liveInputWatts)
        let batInW = max(0, snapshot.liveBatteryWatts)
        let lossW: Double
        if let lossMw = snapshot.telemetry.adapterEfficiencyLossMw, lossMw > 0 {
            lossW = Double(lossMw) / 1000.0
        } else if let eff = snapshot.telemetry.chargerEfficiencyPct, eff > 10, eff < 100 {
            lossW = inW * (1.0 - eff / 100.0)
        } else {
            lossW = inW * 0.08
            usedFallbackEfficiencyEstimate = true
        }

        wallInputWh += inW * dtHours
        batteryStoredWh += batInW * dtHours
        wasteHeatWh += lossW * dtHours
    }

    private func diagnoseBottleneck(
        snapshot: ChargerSnapshot,
        phase: ChargingPhase,
        inW: Double,
        sysW: Double,
        batW: Double,
        isActivelyThermallyThrottled: Bool
    ) -> BottleneckDiagnosis {
        if !snapshot.isExternalConnected {
            return BottleneckDiagnosis(
                title: L10n.tr("Running on Battery"),
                detail: L10n.tr("System drawing %.1f W from battery (%d%% SoC).", sysW, snapshot.battery.socMacOS),
                severity: "info",
                limitingFactor: "Unplugged"
            )
        }
        if snapshot.isPowerTelemetrySettling {
            return BottleneckDiagnosis(
                title: L10n.tr("Charger Connected — BMS Telemetry Settling"),
                detail: L10n.tr("AppleSMC reports %.1f W DC-In (%.1f W system load); waiting for macOS battery gas gauge to refresh.", inW, sysW),
                severity: "info",
                limitingFactor: "Settling"
            )
        }
        if (snapshot.smcSensors.chieRaw ?? 0) != 0 {
            return BottleneckDiagnosis(
                title: L10n.tr("Adapter Pass-Through Inhibited (Force Discharge)"),
                detail: L10n.tr("AppleSMC CHIE is non-zero — Mac is intentionally running off battery while plugged in."),
                severity: "warning",
                limitingFactor: "SMC CHIE Override"
            )
        }
        if batW < -1.0 && sysW > inW + 0.5 {
            return BottleneckDiagnosis(
                title: L10n.tr("Battery Draining While Plugged In"),
                detail: L10n.tr("System load (%.1f W) exceeds charger input (%.1f W) by %.1f W.", sysW, inW, sysW - inW),
                severity: "critical",
                limitingFactor: "Adapter Underpowered for Load"
            )
        }
        if batW < -1.0 {
            return BottleneckDiagnosis(
                title: L10n.tr("Battery Briefly Discharging on AC"),
                detail: L10n.tr("Battery reporting %.1f W while DC-In is %.1f W (transient load spike or BMS hold).", batW, inW),
                severity: "info",
                limitingFactor: "Transient / BMS Hold"
            )
        }
        if isActivelyThermallyThrottled {
            return BottleneckDiagnosis(
                title: L10n.tr("Thermally Throttled Charging"),
                detail: L10n.tr("macOS thermal management is actively reducing charge current to protect battery cells."),
                severity: "warning",
                limitingFactor: "Thermal Limit"
            )
        }
        if phase == .taperCV || phase == .trickleTopOff {
            return BottleneckDiagnosis(
                title: L10n.tr("Normal CV Taper Above 80% SoC"),
                detail: L10n.tr("At %d%% SoC, lithium cells naturally taper current (%.2fC) to protect longevity.", snapshot.battery.socMacOS, batW / max(10, snapshot.battery.fullPackWh)),
                severity: "ok",
                limitingFactor: "Battery Chemistry (CV Taper)"
            )
        }
        if phase == .idleOnAC || phase == .pausedOrLimited {
            return BottleneckDiagnosis(
                title: L10n.tr("Battery Holding Charge on AC"),
                detail: L10n.tr("Power is routed directly to system load; charging is paused or full."),
                severity: "info",
                limitingFactor: "Charge Hold / Full"
            )
        }

        let negotiatedW = Double(snapshot.adapter?.watts ?? 0)
        let maxCurrentA = snapshot.activePortController?.activeContractRdo?.operatingCurrentA ?? (Double(snapshot.adapter?.currentMa ?? 0) / 1000.0)
        if negotiatedW > 0 && negotiatedW <= 62 && maxCurrentA <= 3.05 && snapshot.macProfile.fastChargeTargetWatts >= 90 {
            return BottleneckDiagnosis(
                title: L10n.tr("Capped at 60W (3A Cable or 60W Adapter)"),
                detail: L10n.tr("Contract is limited to 20V × 3A (%.1f W input, %.1f W system load, %+.1f W battery). Use a 5A eMarked 100W/240W cable or MagSafe 3 with a %dW+ charger.", inW, sysW, batW, snapshot.macProfile.fastChargeTargetWatts),
                severity: "warning",
                limitingFactor: "3A / 60W Cap"
            )
        }
        if inW > 10 && sysW > inW * 0.55 && batW < 20 {
            return BottleneckDiagnosis(
                title: L10n.tr("High System Load Sharing Charger Power"),
                detail: L10n.tr("System load (%.1f W) is consuming most of the %.1f W input, leaving %.1f W for charging.", sysW, inW, batW),
                severity: "info",
                limitingFactor: "System Load Share"
            )
        }
        if negotiatedW > 0 && negotiatedW < Double(snapshot.macProfile.fastChargeTargetWatts) * 0.85 {
            return BottleneckDiagnosis(
                title: L10n.tr("Adapter Below Fast-Charge Target"),
                detail: L10n.tr("Connected %d W adapter is below %@'s %d W fast-charge target.", Int(negotiatedW), snapshot.macProfile.displayName, snapshot.macProfile.fastChargeTargetWatts),
                severity: "info",
                limitingFactor: "Adapter Rating"
            )
        }

        return BottleneckDiagnosis(
            title: L10n.tr("Optimal Fast Charging"),
            detail: L10n.tr("Delivering %.1f W into battery (%.1f W wall input, %.1f W system load).", batW, inW, sysW),
            severity: "ok",
            limitingFactor: "None"
        )
    }

    private func estimateChargeTimes(snapshot: ChargerSnapshot, batW: Double, fullWh: Double) -> ChargeTimeEstimate {
        let soc = snapshot.battery.socMacOS
        let drainingPlugged = snapshot.isExternalConnected && batW < -0.8
        guard snapshot.isExternalConnected, batW > 1.0 else {
            return ChargeTimeEstimate(
                minutesTo50: nil,
                minutesTo80: nil,
                minutesTo100: nil,
                isDrainingWhilePlugged: drainingPlugged,
                netBatteryWatts: batW
            )
        }

        func mins(to target: Int, taperMultiplier: Double) -> Int? {
            guard soc < target else { return 0 }
            let neededWh = fullWh * Double(target - soc) / 100.0
            let effW = max(2.0, batW * taperMultiplier)
            return Int((neededWh / effW * 60.0).rounded())
        }

        return ChargeTimeEstimate(
            minutesTo50: mins(to: 50, taperMultiplier: 1.0),
            minutesTo80: mins(to: 80, taperMultiplier: 0.92),
            minutesTo100: mins(to: 100, taperMultiplier: 0.65),
            isDrainingWhilePlugged: false,
            netBatteryWatts: batW
        )
    }

    private func estimateBatteryRuntime(
        snapshot: ChargerSnapshot,
        sysW: Double,
        batW: Double,
        fullWh: Double
    ) -> BatteryRuntimeProfile? {
        let socFrac = min(1.0, max(0.0, Double(snapshot.battery.socMacOS) / 100.0))
        let remainingWh = fullWh * socFrac
        guard remainingWh > 0.1 else { return nil }

        let activeDrawW: Double
        if !snapshot.isExternalConnected {
            activeDrawW = max(abs(batW), sysW)
        } else {
            activeDrawW = sysW
        }

        let currentMins: Int? = activeDrawW >= 1.0 ? Int((remainingWh / activeDrawW * 60.0).rounded()) : nil
        let lightW = 6.0
        let heavyW = 25.0
        let lightMins = Int((remainingWh / lightW * 60.0).rounded())
        let heavyMins = Int((remainingWh / heavyW * 60.0).rounded())

        return BatteryRuntimeProfile(
            remainingWh: remainingWh,
            currentLoadWatts: activeDrawW,
            currentLoadMinutes: currentMins,
            lightLoadWatts: lightW,
            lightLoadMinutes: lightMins,
            heavyLoadWatts: heavyW,
            heavyLoadMinutes: heavyMins
        )
    }
}
