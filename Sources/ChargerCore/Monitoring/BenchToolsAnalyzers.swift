import Foundation

// MARK: - Custom User Devices for Compatibility Matrix

public struct CustomDeviceSpec: Sendable, Codable, Identifiable, Hashable {
    public let id: UUID
    public var name: String
    public var category: String
    public var requiredVoltageV: Double
    public var requiredWatts: Double
    public var requiresPPS: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        category: String = "Accessory",
        requiredVoltageV: Double = 5.0,
        requiredWatts: Double = 10.0,
        requiresPPS: Bool = false
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.requiredVoltageV = requiredVoltageV
        self.requiredWatts = requiredWatts
        self.requiresPPS = requiresPPS
    }
}

public enum CustomDeviceStore {
    public static let storageKey = "customCompatibilityDevicesJSON"

    public static func load(defaults: UserDefaults = .standard) -> [CustomDeviceSpec] {
        guard let json = defaults.string(forKey: storageKey),
              let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([CustomDeviceSpec].self, from: data) else {
            return []
        }
        return decoded
    }

    public static func save(_ devices: [CustomDeviceSpec], defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(devices),
           let str = String(data: data, encoding: .utf8) {
            defaults.set(str, forKey: storageKey)
        }
    }
}

// MARK: - Tool 1: USB Accessory Power Meter (ΔW via AppleSMC PSTR)

public struct AccessoryPowerReading: Sendable, Codable, Hashable {
    public let timestamp: Date
    public let baselineMeanW: Double
    public let baselineNoiseW: Double
    public let loadedMeanW: Double
    public let deltaWatts: Double
    public let estimatedCurrentMaAt5V: Double
    public let batteryDrainPctPerHour: Double
    public let hourlyElectricityCost: Double
    public let confidence: String // "High", "Medium", "Low"
    public let summary: String

    public init(
        timestamp: Date = Date(),
        baselineMeanW: Double,
        baselineNoiseW: Double,
        loadedMeanW: Double,
        deltaWatts: Double,
        estimatedCurrentMaAt5V: Double,
        batteryDrainPctPerHour: Double,
        hourlyElectricityCost: Double,
        confidence: String,
        summary: String
    ) {
        self.timestamp = timestamp
        self.baselineMeanW = baselineMeanW
        self.baselineNoiseW = baselineNoiseW
        self.loadedMeanW = loadedMeanW
        self.deltaWatts = deltaWatts
        self.estimatedCurrentMaAt5V = estimatedCurrentMaAt5V
        self.batteryDrainPctPerHour = batteryDrainPctPerHour
        self.hourlyElectricityCost = hourlyElectricityCost
        self.confidence = confidence
        self.summary = summary
    }
}

public enum AccessoryPowerMeterAnalyzer {
    public static func meanAndStdDev(_ values: [Double]) -> (mean: Double, stdDev: Double) {
        guard !values.isEmpty else { return (0, 0) }
        let mean = values.reduce(0, +) / Double(values.count)
        guard values.count >= 2 else { return (mean, 0) }
        let variance = values.reduce(0.0) { $0 + pow($1 - mean, 2) } / Double(values.count)
        return (mean, sqrt(variance))
    }

    public static func evaluate(
        baselineSamplesW: [Double],
        loadedSamplesW: [Double],
        fullPackWh: Double,
        electricityRatePerKWh: Double = 0.18
    ) -> AccessoryPowerReading {
        let base = meanAndStdDev(baselineSamplesW)
        let loaded = meanAndStdDev(loadedSamplesW)
        let deltaW = max(0.0, loaded.mean - base.mean)
        let estMa5V = (deltaW / 5.0) * 1000.0
        let packWh = max(10.0, fullPackWh)
        let drainPctHr = (deltaW / packWh) * 100.0
        let hourlyCost = (deltaW / 1000.0) * max(0, electricityRatePerKWh)

        let combinedNoise = max(base.stdDev, loaded.stdDev)
        let confidence: String
        if baselineSamplesW.count < 3 || loadedSamplesW.count < 3 || combinedNoise > 2.0 {
            confidence = "Low"
        } else if combinedNoise > 0.8 || (deltaW > 0 && deltaW < combinedNoise) {
            confidence = "Medium"
        } else {
            confidence = "High"
        }

        let summary: String
        if deltaW < 0.2 {
            summary = String(
                format: "Negligible draw (Δ%.2f W; baseline %.1f W ± %.2f W). Device may draw <0.2 W or system load dipped.",
                deltaW, base.mean, base.stdDev
            )
        } else if confidence == "Low" {
            summary = String(
                format: "Est. %.2f W (~%.0f mA @ 5V, %.1f%%/hr battery), but CPU load fluctuated (±%.1f W) — pause background apps and retry.",
                deltaW, estMa5V, drainPctHr, combinedNoise
            )
        } else {
            summary = String(
                format: "Measured %.2f W (~%.0f mA @ 5V) — drains Mac battery ~%.1f%%/hr (%@ confidence).",
                deltaW, estMa5V, drainPctHr, confidence
            )
        }

        return AccessoryPowerReading(
            baselineMeanW: base.mean,
            baselineNoiseW: combinedNoise,
            loadedMeanW: loaded.mean,
            deltaWatts: deltaW,
            estimatedCurrentMaAt5V: estMa5V,
            batteryDrainPctPerHour: drainPctHr,
            hourlyElectricityCost: hourlyCost,
            confidence: confidence,
            summary: summary
        )
    }
}

// MARK: - Tool 3: Multi-Port Charger Splitter Test

public struct SplitterSample: Sendable, Codable, Hashable {
    public let timestamp: Date
    public let isExternalConnected: Bool
    public let negotiatedWatts: Double
    public let liveInputWatts: Double
    public let vbusV: Double

    public init(
        timestamp: Date,
        isExternalConnected: Bool,
        negotiatedWatts: Double,
        liveInputWatts: Double,
        vbusV: Double
    ) {
        self.timestamp = timestamp
        self.isExternalConnected = isExternalConnected
        self.negotiatedWatts = negotiatedWatts
        self.liveInputWatts = liveInputWatts
        self.vbusV = vbusV
    }
}

public struct MultiPortSplitterVerdict: Sendable, Codable, Hashable {
    public let baselineWatts: Double
    public let finalWatts: Double
    public let minWatts: Double
    public let wattageDroppedBy: Double
    public let hadPowerBlackout: Bool
    public let blackoutDurationSec: Double
    public let passed: Bool
    public let summary: String
}

public enum MultiPortSplitterAnalyzer {
    public static func evaluate(baselineWatts: Double, samples: [SplitterSample]) -> MultiPortSplitterVerdict {
        guard !samples.isEmpty else {
            return MultiPortSplitterVerdict(
                baselineWatts: baselineWatts, finalWatts: baselineWatts, minWatts: baselineWatts,
                wattageDroppedBy: 0, hadPowerBlackout: false, blackoutDurationSec: 0,
                passed: true, summary: "No samples captured during splitter watch."
            )
        }

        let sorted = samples.sorted { $0.timestamp < $1.timestamp }
        var blackoutSec: Double = 0
        var blackoutStart: Date? = nil
        var hadBlackout = false

        for s in sorted {
            let isOut = !s.isExternalConnected || (s.vbusV < 2.0 && s.liveInputWatts < 0.5)
            if isOut {
                hadBlackout = true
                if blackoutStart == nil { blackoutStart = s.timestamp }
            } else if let start = blackoutStart {
                blackoutSec += max(0.5, s.timestamp.timeIntervalSince(start))
                blackoutStart = nil
            }
        }
        if let start = blackoutStart, let last = sorted.last {
            blackoutSec += max(0.5, last.timestamp.timeIntervalSince(start))
        }

        let connectedSamples = sorted.filter { $0.isExternalConnected && $0.negotiatedWatts > 0 }
        let finalW = connectedSamples.last?.negotiatedWatts ?? 0
        let minW = connectedSamples.map(\.negotiatedWatts).min() ?? finalW
        let dropW = max(0, baselineWatts - finalW)

        let passed = !hadBlackout && dropW <= 5.0
        let summary: String
        if !hadBlackout && dropW <= 5.0 {
            summary = String(format: "Seamless: Held %.0f W with zero blackout when 2nd device connected.", finalW)
        } else if hadBlackout && dropW > 5.0 {
            summary = String(format: "Renegotiated with %.1fs power blackout and split %.0f W → %.0f W (-%.0f W).", blackoutSec, baselineWatts, finalW, dropW)
        } else if hadBlackout {
            summary = String(format: "Brief %.1fs power blackout during renegotiation, then recovered to %.0f W.", blackoutSec, finalW)
        } else {
            summary = String(format: "Drop-free dynamic split: %.0f W → %.0f W (-%.0f W) with no disconnect.", baselineWatts, finalW, dropW)
        }

        return MultiPortSplitterVerdict(
            baselineWatts: baselineWatts,
            finalWatts: finalW,
            minWatts: minW,
            wattageDroppedBy: dropW,
            hadPowerBlackout: hadBlackout,
            blackoutDurationSec: blackoutSec,
            passed: passed,
            summary: summary
        )
    }
}

// MARK: - Tool 4: Port-by-Port MacBook Health Sweep

public struct PortSweepEntry: Sendable, Codable, Identifiable, Hashable {
    public var id: String { portID }
    public let portID: String
    public let portName: String
    public let capturedAt: Date
    public let negotiatedWatts: Double
    public let vbusV: Double
    public let ibusA: Double
    public let orientation: String
    public let faultCount: Int
    public let usb3LinkFailures: Int
    public let overcurrentCount: Int

    public init(
        portID: String,
        portName: String,
        capturedAt: Date = Date(),
        negotiatedWatts: Double,
        vbusV: Double,
        ibusA: Double,
        orientation: String,
        faultCount: Int,
        usb3LinkFailures: Int,
        overcurrentCount: Int
    ) {
        self.portID = portID
        self.portName = portName
        self.capturedAt = capturedAt
        self.negotiatedWatts = negotiatedWatts
        self.vbusV = vbusV
        self.ibusA = ibusA
        self.orientation = orientation
        self.faultCount = faultCount
        self.usb3LinkFailures = usb3LinkFailures
        self.overcurrentCount = overcurrentCount
    }
}

public struct PortSweepReport: Sendable, Codable, Hashable {
    public let entries: [PortSweepEntry]
    public let isConsistent: Bool
    public let outlierPorts: [String]
    public let summary: String
}

public enum PortSweepAnalyzer {
    public static func evaluate(entries: [PortSweepEntry]) -> PortSweepReport {
        guard entries.count >= 2 else {
            return PortSweepReport(
                entries: entries,
                isConsistent: true,
                outlierPorts: [],
                summary: entries.isEmpty
                    ? "Plug the same charger & cable into each MacBook port and capture to compare."
                    : "Captured 1 port (\(entries[0].portName)). Move the same cable to another port and capture to compare."
            )
        }

        let maxW = entries.map(\.negotiatedWatts).max() ?? 0
        var outliers: [String] = []
        for e in entries {
            var flagged = false
            if maxW - e.negotiatedWatts >= 5.0 { flagged = true }
            if e.overcurrentCount > 0 { flagged = true }
            if e.usb3LinkFailures >= 5 { flagged = true }
            if flagged { outliers.append(e.portName) }
        }

        // Also check VBUS outliers among ports captured at comparable current (within 0.4A of max-VBUS port)
        if let bestV = entries.max(by: { $0.vbusV < $1.vbusV }) {
            for e in entries where e.portID != bestV.portID {
                if abs(e.ibusA - bestV.ibusA) <= 0.40 && (bestV.vbusV - e.vbusV) >= 0.35 {
                    if !outliers.contains(e.portName) { outliers.append(e.portName) }
                }
            }
        }

        let consistent = outliers.isEmpty
        let summary = consistent
            ? "All \(entries.count) tested ports negotiated consistent power (max \(Int(maxW)) W) with healthy voltage and link counters."
            : "Outlier port(s) detected: \(outliers.joined(separator: ", ")) — inspect for lint, worn pins, or lower negotiated wattage."

        return PortSweepReport(
            entries: entries,
            isConsistent: consistent,
            outlierPorts: outliers,
            summary: summary
        )
    }
}

// MARK: - Tool 5: Charging Curve Recorder (SoC% vs Watts & Temp)

public struct ChargingCurvePoint: Sendable, Codable, Identifiable, Hashable {
    public let id: UUID
    public let timestamp: Date
    public let socPercent: Int
    public let inputWatts: Double
    public let batteryWatts: Double
    public let batteryTempC: Double
    public let phase: ChargingPhase

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        socPercent: Int,
        inputWatts: Double,
        batteryWatts: Double,
        batteryTempC: Double,
        phase: ChargingPhase
    ) {
        self.id = id
        self.timestamp = timestamp
        self.socPercent = socPercent
        self.inputWatts = inputWatts
        self.batteryWatts = batteryWatts
        self.batteryTempC = batteryTempC
        self.phase = phase
    }
}

public struct ChargingCurveSummary: Sendable, Codable, Hashable {
    public let pointCount: Int
    public let startSoc: Int
    public let endSoc: Int
    public let peakBatteryWatts: Double
    public let avgBatteryWatts: Double
    public let peakTempC: Double
    public let detectedCVKneeSoc: Int?
    public let durationMinutes: Double
    public let summary: String
}

public enum ChargingCurveAnalyzer {
    public static func summarize(points: [ChargingCurvePoint]) -> ChargingCurveSummary? {
        guard !points.isEmpty else { return nil }
        let sorted = points.sorted { $0.timestamp < $1.timestamp }
        let startSoc = sorted.first!.socPercent
        let endSoc = sorted.last!.socPercent
        let chargingPts = sorted.filter { $0.batteryWatts > 0.5 }
        let peakW = chargingPts.map(\.batteryWatts).max() ?? 0
        let avgW = chargingPts.isEmpty ? 0 : (chargingPts.reduce(0.0) { $0 + $1.batteryWatts } / Double(chargingPts.count))
        let peakT = sorted.map(\.batteryTempC).filter { $0 > 5 }.max() ?? 0
        let durMin = max(0, sorted.last!.timestamp.timeIntervalSince(sorted.first!.timestamp) / 60.0)

        // Detect CC -> CV knee: first SoC >= 65% where batteryWatts drops below 70% of peak CC watts
        let kneeSoc: Int? = {
            guard peakW >= 15.0 else { return nil }
            let threshold = peakW * 0.70
            return sorted.first(where: { $0.socPercent >= 65 && $0.batteryWatts > 0.5 && $0.batteryWatts <= threshold })?.socPercent
        }()

        let kneeText = kneeSoc.map { " · CV taper knee at \($0)%" } ?? ""
        let summary = String(
            format: "%d%% → %d%% over %.1f min · Peak %.1f W (avg %.1f W) · Peak %.1f°C%@",
            startSoc, endSoc, durMin, peakW, avgW, peakT, kneeText
        )

        return ChargingCurveSummary(
            pointCount: sorted.count,
            startSoc: startSoc,
            endSoc: endSoc,
            peakBatteryWatts: peakW,
            avgBatteryWatts: avgW,
            peakTempC: peakT,
            detectedCVKneeSoc: kneeSoc,
            durationMinutes: durMin,
            summary: summary
        )
    }

    public static func exportCSV(points: [ChargingCurvePoint]) -> String {
        var rows = ["Timestamp,SoCPct,InputW,BatteryW,BatteryTempC,Phase"]
        let fmt = ISO8601DateFormatter()
        for p in points {
            rows.append(String(
                format: "%@,%d,%.2f,%.2f,%.2f,%@",
                fmt.string(from: p.timestamp), p.socPercent, p.inputWatts, p.batteryWatts, p.batteryTempC, p.phase.rawValue
            ))
        }
        return rows.joined(separator: "\n")
    }
}
