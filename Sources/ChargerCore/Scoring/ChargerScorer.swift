import Foundation

// MARK: - Charger Quality Score (0–100 / Grades A–F)

public enum ChargerGrade: String, Sendable, Codable, CaseIterable {
    case a = "A"
    case b = "B"
    case c = "C"
    case d = "D"
    case f = "F"

    public static func from(score: Int) -> ChargerGrade {
        switch score {
        case 90...100: return .a
        case 80..<90: return .b
        case 70..<80: return .c
        case 60..<70: return .d
        default: return .f
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if raw == "S" {
            self = .a
            return
        }
        guard let grade = ChargerGrade(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ChargerGrade: \(raw)")
        }
        self = grade
    }
}

public struct ScoreAxis: Sendable, Codable, Identifiable, Hashable {
    public var id: String { name }
    public let name: String
    public let score: Int
    public let maxScore: Int
    public let notes: [String]

    public init(name: String, score: Int, maxScore: Int, notes: [String]) {
        self.name = name
        self.score = score
        self.maxScore = maxScore
        self.notes = notes
    }
}

public enum ScoreVerificationStatus: String, Sendable, Codable, Hashable {
    case unplugged = "Unplugged"
    case preliminary = "Preliminary (Idle)"
    case loadObserved = "Load-Observed"
    case stressVerified = "Stress-Verified"

    public var localizedLabel: String {
        L10n.tr(rawValue)
    }
}

public struct SessionBaselineCounters: Sendable, Codable, Hashable {
    public let portIndex: Int?
    public let portFaultCount: Int
    public let portOvercurrentCount: Int
    public let chargerResetCount: Int
    public let timeThermallyLimitedSec: Int

    public init(
        portIndex: Int? = nil,
        portFaultCount: Int = 0,
        portOvercurrentCount: Int = 0,
        chargerResetCount: Int = 0,
        timeThermallyLimitedSec: Int = 0
    ) {
        self.portIndex = portIndex
        self.portFaultCount = portFaultCount
        self.portOvercurrentCount = portOvercurrentCount
        self.chargerResetCount = chargerResetCount
        self.timeThermallyLimitedSec = timeThermallyLimitedSec
    }

    public static func capture(from snapshot: ChargerSnapshot) -> SessionBaselineCounters {
        SessionBaselineCounters(
            portIndex: snapshot.activePortController?.portIndex,
            portFaultCount: snapshot.activePortController?.totalFaultCount ?? 0,
            portOvercurrentCount: snapshot.activePowerPort?.overcurrentCount ?? 0,
            chargerResetCount: snapshot.chargerHealth.resetCounter,
            timeThermallyLimitedSec: snapshot.chargerHealth.timeChargingThermallyLimitedSec
        )
    }
}

public struct ChargerScoreReport: Sendable, Codable, Hashable {
    public static var defaultScopeDisclaimer: String {
        L10n.tr("Scores USB-PD capability, negotiation integrity, and DC regulation visible to macOS — does not test AC electrical safety, UL/ETL certification, brick temperature, or oscilloscope ripple.")
    }

    public let totalScore: Int
    public let grade: ChargerGrade
    public let axes: [ScoreAxis]
    public let headline: String
    public let targetWatts: Int
    public let negotiatedWatts: Double
    public let verificationStatus: ScoreVerificationStatus
    public let topDeductions: [String]
    public let scopeDisclaimer: String

    public init(
        totalScore: Int,
        grade: ChargerGrade,
        axes: [ScoreAxis],
        headline: String,
        targetWatts: Int,
        negotiatedWatts: Double,
        verificationStatus: ScoreVerificationStatus = .preliminary,
        topDeductions: [String] = [],
        scopeDisclaimer: String = ChargerScoreReport.defaultScopeDisclaimer
    ) {
        self.totalScore = totalScore
        self.grade = grade
        self.axes = axes
        self.headline = headline
        self.targetWatts = targetWatts
        self.negotiatedWatts = negotiatedWatts
        self.verificationStatus = verificationStatus
        self.topDeductions = topDeductions
        self.scopeDisclaimer = scopeDisclaimer
    }
}

public struct StressTestVerdict: Sendable, Codable, Hashable {
    public let timestamp: Date
    public let durationSeconds: Double
    public let idleVbusV: Double
    public let minLoadedVbusV: Double
    public let peakWatts: Double
    public let voltageDroopPercent: Double
    public let effectiveResistanceMOhm: Double
    public let passed: Bool
    public let summary: String
    public let rSquared: Double?
    public let hasCableDropCompensation: Bool
    public let confidence: String
    public let coachingTip: String?

    public init(
        timestamp: Date = Date(),
        durationSeconds: Double,
        idleVbusV: Double,
        minLoadedVbusV: Double,
        peakWatts: Double,
        voltageDroopPercent: Double,
        effectiveResistanceMOhm: Double,
        passed: Bool,
        summary: String,
        rSquared: Double? = nil,
        hasCableDropCompensation: Bool = false,
        confidence: String = "Medium",
        coachingTip: String? = nil
    ) {
        self.timestamp = timestamp
        self.durationSeconds = durationSeconds
        self.idleVbusV = idleVbusV
        self.minLoadedVbusV = minLoadedVbusV
        self.peakWatts = peakWatts
        self.voltageDroopPercent = voltageDroopPercent
        self.effectiveResistanceMOhm = effectiveResistanceMOhm
        self.passed = passed
        self.summary = summary
        self.rSquared = rSquared
        self.hasCableDropCompensation = hasCableDropCompensation
        self.confidence = confidence
        self.coachingTip = coachingTip
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp, durationSeconds, idleVbusV, minLoadedVbusV, peakWatts
        case voltageDroopPercent, effectiveResistanceMOhm, passed, summary
        case rSquared, hasCableDropCompensation, confidence, coachingTip
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        durationSeconds = try c.decode(Double.self, forKey: .durationSeconds)
        idleVbusV = try c.decode(Double.self, forKey: .idleVbusV)
        minLoadedVbusV = try c.decode(Double.self, forKey: .minLoadedVbusV)
        peakWatts = try c.decode(Double.self, forKey: .peakWatts)
        voltageDroopPercent = try c.decode(Double.self, forKey: .voltageDroopPercent)
        effectiveResistanceMOhm = try c.decode(Double.self, forKey: .effectiveResistanceMOhm)
        passed = try c.decode(Bool.self, forKey: .passed)
        summary = try c.decode(String.self, forKey: .summary)
        rSquared = try c.decodeIfPresent(Double.self, forKey: .rSquared)
        hasCableDropCompensation = try c.decodeIfPresent(Bool.self, forKey: .hasCableDropCompensation) ?? false
        confidence = try c.decodeIfPresent(String.self, forKey: .confidence) ?? "Medium"
        coachingTip = try c.decodeIfPresent(String.self, forKey: .coachingTip)
    }
}

public struct LiveStabilityStats: Sendable, Codable, Hashable {
    public let sampleCount: Int
    public let minVbusV: Double?
    public let maxVbusV: Double?
    public let nominalVbusV: Double?
    public let maxDeviationPct: Double?
    public let renegotiationCount: Int
    public let peakObservedAmps: Double?
    public let peakObservedWatts: Double?

    public static let empty = LiveStabilityStats(
        sampleCount: 0, minVbusV: nil, maxVbusV: nil,
        nominalVbusV: nil, maxDeviationPct: nil, renegotiationCount: 0,
        peakObservedAmps: nil, peakObservedWatts: nil
    )

    public init(
        sampleCount: Int,
        minVbusV: Double?,
        maxVbusV: Double?,
        nominalVbusV: Double?,
        maxDeviationPct: Double?,
        renegotiationCount: Int,
        peakObservedAmps: Double? = nil,
        peakObservedWatts: Double? = nil
    ) {
        self.sampleCount = sampleCount
        self.minVbusV = minVbusV
        self.maxVbusV = maxVbusV
        self.nominalVbusV = nominalVbusV
        self.maxDeviationPct = maxDeviationPct
        self.renegotiationCount = renegotiationCount
        self.peakObservedAmps = peakObservedAmps
        self.peakObservedWatts = peakObservedWatts
    }
}

public final class LiveStabilityTracker: @unchecked Sendable {
    private struct Sample {
        let vbusV: Double
        let nominalV: Double?
    }

    private var samples: [Sample] = []
    private var currentNominalV: Double?
    private var lastRdoRaw: UInt32?
    private var renegotiations = 0
    private var peakAmps: Double?
    private var peakWatts: Double?
    private let maxSamples = 180

    public init() {}

    public func reset() {
        samples.removeAll()
        currentNominalV = nil
        lastRdoRaw = nil
        renegotiations = 0
        peakAmps = nil
        peakWatts = nil
    }

    public func record(snapshot: ChargerSnapshot) {
        guard snapshot.isExternalConnected else {
            reset()
            return
        }

        var nominalForSample: Double? = nil
        var transitionedVoltage = false

        if let rdo = snapshot.activePortController?.activeContractRdo {
            nominalForSample = rdo.operatingVoltageV
            if let prev = lastRdoRaw, prev != rdo.raw {
                renegotiations += 1
                if let prevNom = currentNominalV, let newNom = nominalForSample, abs(prevNom - newNom) > 0.25 {
                    transitionedVoltage = true
                }
            }
            lastRdoRaw = rdo.raw
        } else if let mv = snapshot.adapter?.voltageMv, mv > 0 {
            let newNom = Double(mv) / 1000.0
            if let prevNom = currentNominalV, abs(prevNom - newNom) > 0.25 {
                transitionedVoltage = true
            }
            nominalForSample = newNom
        }

        if let nom = nominalForSample {
            currentNominalV = nom
        }

        // Track peak load observed for verification status
        if let a = snapshot.liveIbusAmps, a > 0.05 {
            peakAmps = max(peakAmps ?? a, a)
        }
        let w = snapshot.liveInputWatts
        if w > 0.5 {
            peakWatts = max(peakWatts ?? w, w)
        }

        // Skip recording deviation on the exact transition poll when PDO/PPS voltage steps
        if !transitionedVoltage, let v = snapshot.liveVbusVolts, v > 3.0 {
            samples.append(Sample(vbusV: v, nominalV: currentNominalV))
            if samples.count > maxSamples { samples.removeFirst() }
        }
    }

    public func stats() -> LiveStabilityStats {
        guard !samples.isEmpty else {
            return LiveStabilityStats(
                sampleCount: 0, minVbusV: nil, maxVbusV: nil,
                nominalVbusV: currentNominalV, maxDeviationPct: nil,
                renegotiationCount: renegotiations,
                peakObservedAmps: peakAmps, peakObservedWatts: peakWatts
            )
        }
        // Only compute min/max VBUS within the current nominal voltage tier (within ±15% of currentNominalV)
        // so historical 5V attach samples don't distort a 20V/28V range display.
        let tierSamples: [Sample]
        if let curNom = currentNominalV, curNom > 0 {
            let matching = samples.filter { s in
                if let sNom = s.nominalV {
                    return abs(sNom - curNom) <= 0.25
                }
                return abs(s.vbusV - curNom) / curNom <= 0.15
            }
            tierSamples = matching.isEmpty ? samples : matching
        } else {
            tierSamples = samples
        }

        let minV = tierSamples.map(\.vbusV).min()
        let maxV = tierSamples.map(\.vbusV).max()
        let devs: [Double] = samples.compactMap { s in
            guard let nom = s.nominalV, nom > 0 else { return nil }
            return abs(s.vbusV - nom) / nom * 100.0
        }
        let maxDev = devs.max()
        return LiveStabilityStats(
            sampleCount: samples.count,
            minVbusV: minV,
            maxVbusV: maxV,
            nominalVbusV: currentNominalV,
            maxDeviationPct: maxDev,
            renegotiationCount: renegotiations,
            peakObservedAmps: peakAmps,
            peakObservedWatts: peakWatts
        )
    }
}

public enum ChargerScorer {
    public static func evaluate(
        snapshot: ChargerSnapshot,
        stability: LiveStabilityStats = .empty,
        stressVerdict: StressTestVerdict? = nil,
        sessionBaseline: SessionBaselineCounters? = nil
    ) -> ChargerScoreReport {
        let targetW = max(20, snapshot.macProfile.fastChargeTargetWatts)
        let adapterW = Double(snapshot.adapter?.watts ?? 0)
        let pc = snapshot.activePortController
        let pdos = pc?.decodedPDOs ?? []
        let maxPdoW = pdos.map(\.maxWatts).max() ?? 0
        let negotiatedW = max(adapterW, pc?.activeContractRdo?.operatingPowerW ?? maxPdoW)

        // Axis 1: Power Headroom for This Mac (35 pts)
        var a1 = 0
        var a1Notes: [String] = []
        let ratio = negotiatedW / Double(targetW)
        if negotiatedW <= 0 {
            a1 = 0
            a1Notes.append(L10n.tr("No external power source connected."))
        } else {
            a1 = min(35, Int((min(ratio, 1.0) * 32.0).rounded()) + (ratio >= 1.0 ? 3 : 0))
            a1Notes.append(L10n.tr("%.1f W negotiated vs %d W target (%.0f%%).", negotiatedW, targetW, ratio * 100))
            if negotiatedW < Double(snapshot.macProfile.peakLoadWatts) {
                a1Notes.append(L10n.tr("Below peak system load (%d W) — battery may drain under heavy CPU/GPU load.", snapshot.macProfile.peakLoadWatts))
            }
        }

        // Axis 2: USB-PD Capability & Modernity (25 pts)
        var a2 = 0
        var a2Notes: [String] = []
        let voltages = pdos.map(\.maxVoltageV)
        let has5 = voltages.contains { abs($0 - 5.0) < 0.5 }
        let has9 = voltages.contains { abs($0 - 9.0) < 0.6 }
        let has15 = voltages.contains { abs($0 - 15.0) < 0.8 }
        let has20 = voltages.contains { abs($0 - 20.0) < 1.0 }
        let hasEPR = pdos.contains { $0.isEPR || $0.maxVoltageV >= 27.5 }
        let hasProgrammable = pdos.contains { $0.isProgrammable }
        let unconstrained = pdos.contains { $0.unconstrainedPower }
        // Match FedDetail strictly to active port controller index first
        let fed = pc.flatMap { activePC in
            snapshot.fedDetails.first { $0.portIndex == activePC.portIndex }
        } ?? snapshot.fedDetails.first { $0.externalConnected }
          ?? snapshot.fedDetails.first { $0.pdSpecRevision > 0 }

        if has5 { a2 += 3 }
        if has9 { a2 += 3 }
        if has15 { a2 += 3 }
        if has20 { a2 += 5 }
        if hasEPR { a2 += 3; a2Notes.append(L10n.tr("Supports USB-PD 3.1 EPR (>20V).")) }
        if hasProgrammable { a2 += 4; a2Notes.append(L10n.tr("Supports programmable supply (PPS/AVS).")) }
        if unconstrained { a2 += 2; a2Notes.append(L10n.tr("Dedicated wall power (Unconstrained Power flag set).")) }
        if let rev = fed?.pdSpecRevision, rev >= 2 { a2 += 2; a2Notes.append(L10n.tr("PD Spec Rev %d.0 reported.", rev + 1)) }
        if pdos.isEmpty && negotiatedW > 0 {
            a2 = 10
            a2Notes.append(L10n.tr("Adapter reported %d W without detailed PDO table.", Int(negotiatedW)))
        }
        a2 = min(25, a2)
        if a2Notes.isEmpty { a2Notes.append(L10n.tr("Standard fixed-voltage PDO ladder (%d PDOs).", pdos.count)) }

        // Axis 3: Protocol & Negotiation Integrity (15 pts)
        var a3 = 15
        var a3Notes: [String] = []
        let rawFaults = pc?.totalFaultCount ?? 0
        let rawOC = snapshot.activePowerPort?.overcurrentCount ?? 0

        if let baseline = sessionBaseline, baseline.portIndex == nil || baseline.portIndex == pc?.portIndex {
            let deltaFaults = max(0, rawFaults - baseline.portFaultCount)
            let deltaOC = max(0, rawOC - baseline.portOvercurrentCount)
            if deltaFaults > 0 {
                a3 -= min(10, deltaFaults * 3)
                a3Notes.append(L10n.tr("%d new port controller fault(s) occurred with this charger.", deltaFaults))
            } else if rawFaults > 0 {
                a3Notes.append(L10n.tr("0 faults this session (port had %d prior fault(s) since boot — not penalized).", rawFaults))
            }
            if deltaOC > 0 {
                a3 -= 5
                a3Notes.append(L10n.tr("%d new overcurrent event(s) occurred with this charger.", deltaOC))
            } else if rawOC > 0 {
                a3Notes.append(L10n.tr("0 overcurrent events this session (%d prior since boot).", rawOC))
            }
        } else {
            if rawFaults > 0 {
                a3 -= min(10, rawFaults * 3)
                a3Notes.append(L10n.tr("%d boot-cumulative port controller fault(s) detected.", rawFaults))
            }
            if rawOC > 0 {
                a3 -= 5
                a3Notes.append(L10n.tr("Boot-cumulative overcurrent events on port (%d).", rawOC))
            }
        }

        let healthReasons = USBPDDecoder.decodeChargingReasonDetails(
            slowReason: snapshot.chargerHealth.slowChargingReason,
            inhibitReason: snapshot.chargerHealth.chargerInhibitReason,
            notChargingReason: snapshot.chargerHealth.notChargingReason,
            ilimBackoff: snapshot.chargerHealth.hwIlimBackoffReason
        )
        let penalizingHealth = healthReasons.filter { $0.severity == "warning" || $0.severity == "critical" }
        if !penalizingHealth.isEmpty {
            a3 -= min(6, penalizingHealth.count * 3)
            a3Notes.append(L10n.tr("Hardware flags: %@.", penalizingHealth.map(\.summary).joined(separator: ", ")))
        } else if !healthReasons.isEmpty {
            a3Notes.append(L10n.tr("Info flags: %@.", healthReasons.map(\.summary).joined(separator: ", ")))
        }
        a3 = max(0, a3)
        if a3Notes.isEmpty { a3Notes.append(L10n.tr("Zero mismatches, hard resets, short detects, or ILIM backoffs.")) }

        // Axis 4: Live Electrical Quality & Stability (15 pts)
        var a4 = 15
        var a4Notes: [String] = []
        let verificationStatus: ScoreVerificationStatus
        if !snapshot.isExternalConnected {
            verificationStatus = .unplugged
        } else if stressVerdict != nil {
            verificationStatus = .stressVerified
        } else {
            let peakA = max(stability.peakObservedAmps ?? 0, snapshot.liveIbusAmps ?? 0)
            let peakW = max(stability.peakObservedWatts ?? 0, snapshot.liveInputWatts)
            if peakA >= 1.5 || (negotiatedW > 0 && peakW >= negotiatedW * 0.30) {
                verificationStatus = .loadObserved
            } else {
                verificationStatus = .preliminary
            }
        }

        if let dev = stability.maxDeviationPct {
            if dev > 5.0 {
                a4 -= 6
                a4Notes.append(L10n.tr("VBUS deviated %.1f%% from nominal (>±5%% USB-PD spec).", dev))
            } else if dev > 3.0 {
                a4 -= 2
                a4Notes.append(L10n.tr("Moderate VBUS sag/deviation (%.1f%%).", dev))
            } else {
                a4Notes.append(L10n.tr("Tight VBUS regulation (±%.1f%%).", dev))
            }
        }
        if let eff = snapshot.telemetry.chargerEfficiencyPct, eff > 0 {
            if eff < 80 {
                a4 -= 3
                a4Notes.append(L10n.tr("Lower Mac DC-DC stage efficiency (%.0f%%).", eff))
            } else {
                a4Notes.append(L10n.tr("Mac DC-DC stage efficiency %.0f%%.", eff))
            }
        }
        let resetDelta: Int = {
            if let baseline = sessionBaseline {
                return max(0, snapshot.chargerHealth.resetCounter - baseline.chargerResetCount)
            }
            return snapshot.chargerHealth.resetCounter
        }()
        if resetDelta > 0 {
            a4 -= 4
            a4Notes.append(L10n.tr("Mid-session charger resets: %d.", resetDelta))
        }
        if let stress = stressVerdict {
            if !stress.passed {
                a4 -= 5
                a4Notes.append(L10n.tr("Stress test failed: %@", stress.summary))
            } else if stress.hasCableDropCompensation {
                a4Notes.append(L10n.tr("Stress test passed with cable-drop compensation (%.1f%% max droop).", stress.voltageDroopPercent))
            } else {
                a4Notes.append(L10n.tr("Stress test passed (%.1f%% droop, %.0f mΩ, %@ confidence).", stress.voltageDroopPercent, stress.effectiveResistanceMOhm, L10n.tr(stress.confidence)))
            }
        } else if verificationStatus == .preliminary {
            a4Notes.append(L10n.tr("Preliminary (idle/light load only) — run the 30s Stress Test to verify regulation under load."))
        } else if verificationStatus == .loadObserved {
            a4Notes.append(L10n.tr("Observed under active load — run the 30s Stress Test for full R_eff measurement."))
        }
        a4 = max(0, a4)
        if a4Notes.isEmpty { a4Notes.append(L10n.tr("Electrical regulation nominal.")) }

        // Axis 5: Identity & Transparency (10 pts)
        var a5 = 0
        var a5Notes: [String] = []
        if let ad = snapshot.adapter {
            if let m = ad.manufacturer, !m.isEmpty { a5 += 2 }
            if let n = ad.name, !n.isEmpty { a5 += 2 }
            if ad.adapterID != nil || (ad.serialString?.isEmpty == false) { a5 += 2 }
            if !ad.sharedSource { a5 += 2 } else { a5Notes.append(L10n.tr("Shared multi-port power source.")) }
            if snapshot.activePowerPort?.portAuthenticated == true || ad.familyCode == 0xE000400C {
                a5 += 2
                a5Notes.append(L10n.tr("Port/adapter identity verified."))
            } else if let vid = fed?.vendorID, vid != 0 {
                a5 += 2
                a5Notes.append(L10n.tr("USB-PD VID 0x%04X (%@).", vid, USBVendorDatabase.vendorName(for: vid) ?? L10n.tr("Registered")))
            }
        }
        a5 = min(10, a5)
        if a5Notes.isEmpty {
            a5Notes.append(a5 >= 6 ? L10n.tr("Standard USB-PD metadata present.") : L10n.tr("Minimal adapter identity metadata."))
        }

        let axes = [
            ScoreAxis(name: L10n.tr("Power Headroom"), score: a1, maxScore: 35, notes: a1Notes),
            ScoreAxis(name: L10n.tr("USB-PD Capability"), score: a2, maxScore: 25, notes: a2Notes),
            ScoreAxis(name: L10n.tr("Protocol Integrity"), score: a3, maxScore: 15, notes: a3Notes),
            ScoreAxis(name: L10n.tr("Electrical Stability"), score: a4, maxScore: 15, notes: a4Notes),
            ScoreAxis(name: L10n.tr("Identity & Transparency"), score: a5, maxScore: 10, notes: a5Notes)
        ]

        // Build concise always-visible top takeaways / deductions for the UI
        var topDeductions: [String] = []
        if snapshot.isExternalConnected {
            if a1 < 35 && negotiatedW > 0 {
                topDeductions.append(L10n.tr("Power Headroom (-%d pts): %.0f W negotiated vs %d W target.", 35 - a1, negotiatedW, targetW))
            }
            if a2 < 22 {
                var missing: [String] = []
                if !hasProgrammable { missing.append("PPS/AVS") }
                if !hasEPR && snapshot.macProfile.supportsEPR140W { missing.append("28V EPR") }
                if !has20 { missing.append("20V PDO") }
                if !missing.isEmpty {
                    topDeductions.append(L10n.tr("USB-PD Capability (-%d pts): Missing %@.", 25 - a2, missing.joined(separator: ", ")))
                }
            }
            if a3 < 15 {
                topDeductions.append(L10n.tr("Protocol Integrity (-%d pts): %@", 15 - a3, a3Notes.first ?? L10n.tr("Faults detected.")))
            }
            if a4 < 15 {
                topDeductions.append(L10n.tr("Electrical Stability (-%d pts): %@", 15 - a4, a4Notes.first ?? L10n.tr("Regulation issue.")))
            }
            if a5 < 8 {
                topDeductions.append(L10n.tr("Identity (-%d pts): %@", 10 - a5, a5Notes.first ?? L10n.tr("Limited adapter metadata.")))
            }
            if topDeductions.isEmpty && verificationStatus == .preliminary {
                topDeductions.append(L10n.tr("No deductions at idle — run the 30s Stress Test in Live Telemetry to verify under load."))
            }
        }

        let total = snapshot.isExternalConnected ? axes.reduce(0) { $0 + $1.score } : 0
        let grade = ChargerGrade.from(score: total)
        let headline: String
        if !snapshot.isExternalConnected {
            headline = L10n.tr("On Battery — connect a charger to score")
        } else {
            switch grade {
            case .a: headline = L10n.tr("Great match for %@", snapshot.macProfile.displayName)
            case .b: headline = L10n.tr("Capable charger with minor headroom or feature limits")
            case .c: headline = L10n.tr("Adequate for light use; slows under heavy load")
            case .d: headline = L10n.tr("Underpowered or unstable for this Mac")
            case .f: headline = L10n.tr("Faulty or severely underpowered source")
            }
        }

        return ChargerScoreReport(
            totalScore: total,
            grade: grade,
            axes: axes,
            headline: headline,
            targetWatts: targetW,
            negotiatedWatts: negotiatedW,
            verificationStatus: verificationStatus,
            topDeductions: topDeductions
        )
    }
}

// MARK: - Battery Health Analyzer

public struct BatteryHealthAssessment: Sendable, Codable, Hashable {
    public let healthPercent: Double
    public let conditionLabel: String
    public let cellImbalanceMv: Int?
    public let imbalanceStatus: String
    public let averageWeightedRaMOhm: Double?
    public let peakBatteryTempC: Double?
    public let safetyWarnings: [String]
    public let recommendations: [String]
}

public enum BatteryHealthAnalyzer {
    public static func analyze(snapshot: ChargerSnapshot) -> BatteryHealthAssessment {
        let bat = snapshot.battery
        let health = bat.healthPercent
        let condition: String
        switch health {
        case 85...: condition = L10n.tr("Healthy")
        case 80..<85: condition = L10n.tr("Normal Aging")
        case 70..<80: condition = L10n.tr("Degraded")
        default: condition = health > 0 ? L10n.tr("Service Recommended") : L10n.tr("Unavailable")
        }

        let imbalance = bat.cellImbalanceMv
        let imbalanceStatus: String
        if let d = imbalance {
            if d <= 15 { imbalanceStatus = L10n.tr("Balanced (%d mV)", d) }
            else if d <= 40 { imbalanceStatus = L10n.tr("Mild Spread (%d mV)", d) }
            else { imbalanceStatus = L10n.tr("High Imbalance (%d mV)", d) }
        } else {
            imbalanceStatus = L10n.tr("Not reported by this Mac")
        }

        let ras = bat.banks.compactMap(\.weightedRaMOhm)
        let avgRa = ras.isEmpty ? nil : Double(ras.reduce(0, +)) / Double(ras.count)

        let allTemps = [bat.temperatureC, bat.virtualTemperatureC].compactMap { $0 } + snapshot.smcSensors.batteryTempsC
        let peakTemp = allTemps.max()

        var warnings: [String] = []
        if let pf = bat.permanentFailureStatus, pf != 0 {
            warnings.append(L10n.tr("PermanentFailureStatus non-zero (%d)", pf))
        }
        if let ft = bat.faultType, ft != 0 {
            warnings.append(L10n.tr("Battery FaultType reported (%d)", ft))
        }
        if let dc = bat.cellDisconnectCount, dc > 0 {
            warnings.append(L10n.tr("Cell disconnect events: %d", dc))
        }
        if let t = peakTemp, t >= 42.0 {
            warnings.append(L10n.tr("Elevated battery temperature (%.1f °C)", t))
        }

        var recs: [String] = []
        if health > 0 && health < 80 {
            recs.append(L10n.tr("Capacity is below 80% of design; consider service if runtime is insufficient."))
        }
        if let d = imbalance, d > 40 {
            recs.append(L10n.tr("Cell bank spread exceeds 40 mV; a full 100% charge + 2h hold helps BMS cell balancing."))
        }
        if let designCycles = bat.designCycleCount, designCycles > 0, bat.cycleCount > Int(Double(designCycles) * 0.8) {
            recs.append(L10n.tr("Cycle count (%d/%d) is nearing design life; an 80%% charge cap reduces wear.", bat.cycleCount, designCycles))
        }
        if recs.isEmpty {
            recs.append(L10n.tr("Pack cells, impedance, and thermal readings are within normal operating limits."))
        }

        return BatteryHealthAssessment(
            healthPercent: health,
            conditionLabel: condition,
            cellImbalanceMv: imbalance,
            imbalanceStatus: imbalanceStatus,
            averageWeightedRaMOhm: avgRa,
            peakBatteryTempC: peakTemp,
            safetyWarnings: warnings,
            recommendations: recs
        )
    }
}
