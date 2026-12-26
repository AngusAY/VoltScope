import Foundation

// MARK: - 30s Load & Voltage-Sag Stress Test

public struct StressTestSample: Sendable, Codable, Identifiable, Hashable {
    public let id: UUID
    public let elapsedSec: Double
    public let vbusV: Double
    public let ibusA: Double
    public let watts: Double

    public init(id: UUID = UUID(), elapsedSec: Double, vbusV: Double, ibusA: Double, watts: Double) {
        self.id = id
        self.elapsedSec = elapsedSec
        self.vbusV = vbusV
        self.ibusA = ibusA
        self.watts = watts
    }
}

public enum LoadStressAnalyzer {
    /// Computes voltage droop %, OLS linear-regression source+cable resistance (mΩ),
    /// R² goodness-of-fit, cable-drop compensation detection, and actionable coaching.
    public static func evaluate(samples: [StressTestSample], nominalVoltageV: Double? = nil) -> StressTestVerdict {
        let valid = samples.filter { $0.vbusV > 3.0 }
        let working = valid.isEmpty ? samples : valid
        guard !working.isEmpty else {
            return StressTestVerdict(
                durationSeconds: 0,
                idleVbusV: 0,
                minLoadedVbusV: 0,
                peakWatts: 0,
                voltageDroopPercent: 0,
                effectiveResistanceMOhm: 0,
                passed: false,
                summary: "No voltage samples captured.",
                rSquared: nil,
                hasCableDropCompensation: false,
                confidence: "Low",
                coachingTip: "Ensure a charger is connected and try running the stress test again."
            )
        }

        let sortedByCurrent = working.sorted { $0.ibusA < $1.ibusA }
        let minCurrentSample = sortedByCurrent.first!
        let maxCurrentSample = sortedByCurrent.last!
        let idleV = nominalVoltageV ?? max(minCurrentSample.vbusV, working.map(\.vbusV).max() ?? minCurrentSample.vbusV)
        let minV = working.map(\.vbusV).min() ?? idleV
        let maxV = working.map(\.vbusV).max() ?? idleV
        let peakW = working.map(\.watts).max() ?? 0
        let duration = (working.map(\.elapsedSec).max() ?? 0) - (working.map(\.elapsedSec).min() ?? 0)

        // Spec compliance droop vs nominal/idle voltage (also check >+5% overvoltage)
        let droopV = max(0, idleV - minV)
        let overV = max(0, maxV - idleV)
        let droopPct = idleV > 0 ? (droopV / idleV) * 100.0 : 0
        let maxDevPct = idleV > 0 ? (max(droopV, overV) / idleV) * 100.0 : 0
        let deltaI = maxCurrentSample.ibusA - minCurrentSample.ibusA

        // Ordinary Least Squares (OLS) regression: V = a + slope * I  =>  R_eff = -slope * 1000 mΩ
        let n = Double(working.count)
        let meanI = working.reduce(0.0) { $0 + $1.ibusA } / n
        let meanV = working.reduce(0.0) { $0 + $1.vbusV } / n
        var covIV = 0.0
        var varI = 0.0
        var ssTot = 0.0
        for s in working {
            let di = s.ibusA - meanI
            let dv = s.vbusV - meanV
            covIV += di * dv
            varI += di * di
            ssTot += dv * dv
        }

        let slope = varI > 1e-6 ? (covIV / varI) : 0.0
        let intercept = meanV - slope * meanI
        var ssRes = 0.0
        for s in working {
            let pred = intercept + slope * s.ibusA
            let err = s.vbusV - pred
            ssRes += err * err
        }
        let rSquared: Double? = (working.count >= 3 && varI > 1e-6 && ssTot > 1e-9)
            ? max(0.0, min(1.0, 1.0 - (ssRes / ssTot)))
            : nil

        // Detect active cable-drop compensation (VBUS intentionally rises with current within +5% spec)
        let hasCableDropComp = deltaI >= 0.30 && slope > 0.02 && maxDevPct <= 5.0
        let rEffMOhm: Double
        if hasCableDropComp || deltaI < 0.15 {
            rEffMOhm = 0
        } else {
            rEffMOhm = max(0.0, -slope * 1000.0)
        }

        // Confidence rating
        let confidence: String
        if deltaI < 0.35 || working.count < 3 {
            confidence = "Low"
        } else if deltaI < 1.0 || (!hasCableDropComp && rEffMOhm > 25 && (rSquared ?? 1.0) < 0.5) {
            confidence = "Medium"
        } else {
            confidence = "High"
        }

        let passed = maxDevPct <= 5.0 && (deltaI < 0.15 || hasCableDropComp || rEffMOhm <= 650.0)

        let summary: String
        let coachingTip: String?
        if droopPct > 5.0 {
            summary = String(format: "Excessive VBUS droop (%.2f%% > 5%% USB-PD spec), R_eff ≈ %.0f mΩ.", droopPct, rEffMOhm)
            coachingTip = "Re-test with a known-good short 5A cable to isolate whether this sag is caused by the cable or the charger brick."
        } else if maxDevPct > 5.0 {
            summary = String(format: "VBUS exceeded +5%% USB-PD spec (max %.2f V vs %.2f V nominal).", maxV, idleV)
            coachingTip = "Unusual over-voltage under load — inspect with another cable or stop using this charger if reproducible."
        } else if hasCableDropComp {
            summary = String(format: "Cable-drop compensation active: VBUS rose slightly under %.1f W load (%.2f%% droop, %@ confidence).", peakW, droopPct, confidence)
            coachingTip = "This charger slightly raises voltage under load to offset cable resistance."
        } else if deltaI < 0.35 {
            summary = String(format: "Stable VBUS (%.2f%% droop at %.1f W); small ΔI (%.2f A) limited R_eff accuracy.", droopPct, peakW, max(0, deltaI))
            coachingTip = "Battery SoC may be high (>80% CV taper) or charger idle. Discharge below 75% SoC and re-run for a high-confidence R_eff measurement."
        } else if rEffMOhm > 450.0 {
            summary = String(format: "High cable/connector impedance (R_eff ≈ %.0f mΩ), droop %.2f%%.", rEffMOhm, droopPct)
            coachingTip = "Re-test with a shorter, thicker 5A/240W USB-C cable — if R_eff drops sharply, the previous cable has high wire or plug resistance."
        } else {
            summary = String(format: "Clean regulation: %.2f%% droop at %.1f W peak (R_eff ≈ %.0f mΩ, %@ confidence).", droopPct, peakW, rEffMOhm, confidence)
            coachingTip = rEffMOhm > 300.0
                ? "Moderate loop impedance (>300 mΩ). Try a shorter 5A cable if you want tighter voltage headroom."
                : nil
        }

        return StressTestVerdict(
            durationSeconds: max(1, duration),
            idleVbusV: idleV,
            minLoadedVbusV: minV,
            peakWatts: peakW,
            voltageDroopPercent: droopPct,
            effectiveResistanceMOhm: rEffMOhm,
            passed: passed,
            summary: summary,
            rSquared: rSquared,
            hasCableDropCompensation: hasCableDropComp,
            confidence: confidence,
            coachingTip: coachingTip
        )
    }
}

// MARK: - Sustained-Load Thermal Watch (5 / 15 min Passive Monitor)

public struct SustainedWatchVerdict: Sendable, Codable, Hashable {
    public let startedAt: Date
    public let completedAt: Date
    public let startNegotiatedWatts: Int
    public let minNegotiatedWatts: Int
    public let peakLiveWatts: Double
    public let minVbusV: Double
    public let maxVbusV: Double
    public let wattageDropEvents: Int
    public let resetsObserved: Int
    public let newFaultsObserved: Int
    public let passed: Bool
    public let summary: String

    public var durationMinutes: Double {
        max(0, completedAt.timeIntervalSince(startedAt) / 60.0)
    }
}

// MARK: - Cable A/B & USB-C Flip Test Wizards

public struct CableCaptureSample: Sendable, Codable, Hashable {
    public let label: String
    public let capturedAt: Date
    public let negotiatedWatts: Double
    public let vbusV: Double
    public let ibusA: Double
    public let orientation: String
    public let maxPdoCurrentA: Double
    public let faultCount: Int
}

public struct CableABComparison: Sendable, Codable, Hashable {
    public let cableA: CableCaptureSample
    public let cableB: CableCaptureSample
    public let winnerLabel: String
    public let isLoadComparable: Bool
    public let currentDeltaA: Double
    public let summary: String

    public static func compare(a: CableCaptureSample, b: CableCaptureSample) -> CableABComparison {
        let currentDelta = abs(a.ibusA - b.ibusA)
        let loadComparable = currentDelta <= 0.40
        let deltaW = b.negotiatedWatts - a.negotiatedWatts
        let deltaV = b.vbusV - a.vbusV

        let winner: String
        let summary: String
        if a.faultCount != b.faultCount {
            winner = a.faultCount < b.faultCount ? a.label : b.label
            summary = String(
                format: "%@ vs %@: faults %d vs %d, Δ%+.1f W (Winner: %@ — fewer faults).",
                a.label, b.label, a.faultCount, b.faultCount, deltaW, winner
            )
        } else if abs(deltaW) >= 2.0 {
            winner = a.negotiatedWatts > b.negotiatedWatts ? a.label : b.label
            summary = String(
                format: "%@ vs %@: Δ%+.1f W negotiated, Δ%+.3f V VBUS (Winner: %@ — higher power ceiling).",
                a.label, b.label, deltaW, deltaV, winner
            )
        } else if !loadComparable {
            winner = "Inconclusive"
            summary = String(
                format: "Inconclusive VBUS comparison: live load differed by %.2f A (%.2f A vs %.2f A). Re-capture both cables at a similar current draw / SoC.",
                currentDelta, a.ibusA, b.ibusA
            )
        } else if abs(deltaV) >= 0.15 {
            winner = a.vbusV > b.vbusV ? a.label : b.label
            summary = String(
                format: "%@ vs %@ at comparable load (ΔI %.2f A): Δ%+.3f V VBUS (Winner: %@ — lower voltage drop).",
                a.label, b.label, currentDelta, deltaV, winner
            )
        } else {
            winner = "Tie"
            summary = String(
                format: "%@ vs %@ at comparable load (ΔI %.2f A): Δ%+.1f W, Δ%+.3f V VBUS (Tie — equivalent performance).",
                a.label, b.label, currentDelta, deltaW, deltaV
            )
        }
        return CableABComparison(
            cableA: a,
            cableB: b,
            winnerLabel: winner,
            isLoadComparable: loadComparable,
            currentDeltaA: currentDelta,
            summary: summary
        )
    }
}

public struct FlipTestResult: Sendable, Codable, Hashable {
    public let sideA: CableCaptureSample
    public let sideB: CableCaptureSample
    public let isSymmetric: Bool
    public let summary: String

    public static func evaluate(sideA: CableCaptureSample, sideB: CableCaptureSample) -> FlipTestResult {
        let wattsDiff = abs(sideA.negotiatedWatts - sideB.negotiatedWatts)
        let voltDiff = abs(sideA.vbusV - sideB.vbusV)
        let symmetric = wattsDiff <= 2.0 && voltDiff <= 0.35 && sideA.faultCount == sideB.faultCount
        let summary = symmetric
            ? String(format: "Symmetric CC1/CC2 contact (Δ%.1f W, Δ%.3f V).", wattsDiff, voltDiff)
            : String(format: "Asymmetric flip detected (Δ%.1f W, Δ%.3f V) — inspect USB-C pins or cable wear.", wattsDiff, voltDiff)
        return FlipTestResult(sideA: sideA, sideB: sideB, isSymmetric: symmetric, summary: summary)
    }
}
