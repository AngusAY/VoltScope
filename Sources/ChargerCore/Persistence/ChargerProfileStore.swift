import Foundation

// MARK: - Saved Charger Profiles & Session Benchmarks

public struct SavedChargerProfile: Sendable, Codable, Identifiable, Hashable {
    public let id: String // Deterministic fingerprint
    public var customName: String
    public var detectedName: String
    public var manufacturer: String?
    public var model: String?
    public var fwVersion: String?
    public var hwVersion: String?
    public var vendorID: UInt16?
    public var productID: UInt16?
    public var adapterPowerTier: Int?
    public var watts: Int
    public var familyName: String
    public var lastScore: Int
    public var lastGrade: ChargerGrade
    public var pdoCount: Int
    public var hasProgrammablePDO: Bool
    public var hasEPR: Bool
    public var lastSeen: Date
    public var timesConnected: Int
    public var lastStressVerdict: StressTestVerdict?

    public init(
        id: String,
        customName: String,
        detectedName: String,
        manufacturer: String?,
        model: String? = nil,
        fwVersion: String? = nil,
        hwVersion: String? = nil,
        vendorID: UInt16? = nil,
        productID: UInt16? = nil,
        adapterPowerTier: Int? = nil,
        watts: Int,
        familyName: String,
        lastScore: Int,
        lastGrade: ChargerGrade,
        pdoCount: Int,
        hasProgrammablePDO: Bool,
        hasEPR: Bool,
        lastSeen: Date = Date(),
        timesConnected: Int = 1,
        lastStressVerdict: StressTestVerdict? = nil
    ) {
        self.id = id
        self.customName = customName
        self.detectedName = detectedName
        self.manufacturer = manufacturer
        self.model = model
        self.fwVersion = fwVersion
        self.hwVersion = hwVersion
        self.vendorID = vendorID
        self.productID = productID
        self.adapterPowerTier = adapterPowerTier
        self.watts = watts
        self.familyName = familyName
        self.lastScore = lastScore
        self.lastGrade = lastGrade
        self.pdoCount = pdoCount
        self.hasProgrammablePDO = hasProgrammablePDO
        self.hasEPR = hasEPR
        self.lastSeen = lastSeen
        self.timesConnected = timesConnected
        self.lastStressVerdict = lastStressVerdict
    }

    private enum CodingKeys: String, CodingKey {
        case id, customName, detectedName, manufacturer, model, fwVersion, hwVersion
        case vendorID, productID, adapterPowerTier, watts, familyName
        case lastScore, lastGrade, pdoCount, hasProgrammablePDO, hasEPR
        case lastSeen, timesConnected, lastStressVerdict
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        customName = try c.decode(String.self, forKey: .customName)
        detectedName = try c.decode(String.self, forKey: .detectedName)
        manufacturer = try c.decodeIfPresent(String.self, forKey: .manufacturer)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        fwVersion = try c.decodeIfPresent(String.self, forKey: .fwVersion)
        hwVersion = try c.decodeIfPresent(String.self, forKey: .hwVersion)
        vendorID = try c.decodeIfPresent(UInt16.self, forKey: .vendorID)
        productID = try c.decodeIfPresent(UInt16.self, forKey: .productID)
        adapterPowerTier = try c.decodeIfPresent(Int.self, forKey: .adapterPowerTier)
        watts = try c.decode(Int.self, forKey: .watts)
        familyName = try c.decode(String.self, forKey: .familyName)
        lastScore = try c.decode(Int.self, forKey: .lastScore)
        lastGrade = try c.decode(ChargerGrade.self, forKey: .lastGrade)
        pdoCount = try c.decode(Int.self, forKey: .pdoCount)
        hasProgrammablePDO = try c.decode(Bool.self, forKey: .hasProgrammablePDO)
        hasEPR = try c.decode(Bool.self, forKey: .hasEPR)
        lastSeen = try c.decode(Date.self, forKey: .lastSeen)
        timesConnected = try c.decode(Int.self, forKey: .timesConnected)
        lastStressVerdict = try c.decodeIfPresent(StressTestVerdict.self, forKey: .lastStressVerdict)
    }
}

public struct ChargingSessionRecord: Sendable, Codable, Identifiable, Hashable {
    public let id: UUID
    public let chargerFingerprint: String
    public let chargerName: String
    public let startedAt: Date
    public let endedAt: Date
    public let startSoc: Int
    public let endSoc: Int
    public let peakInputWatts: Double
    public let wallInputWh: Double
    public let batteryStoredWh: Double
    public let wasteHeatWh: Double
    public let peakBatteryTempC: Double?
    public let estimatedCost: Double

    public init(
        id: UUID = UUID(),
        chargerFingerprint: String,
        chargerName: String,
        startedAt: Date,
        endedAt: Date,
        startSoc: Int,
        endSoc: Int,
        peakInputWatts: Double,
        wallInputWh: Double,
        batteryStoredWh: Double,
        wasteHeatWh: Double,
        peakBatteryTempC: Double?,
        estimatedCost: Double
    ) {
        self.id = id
        self.chargerFingerprint = chargerFingerprint
        self.chargerName = chargerName
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.startSoc = startSoc
        self.endSoc = endSoc
        self.peakInputWatts = peakInputWatts
        self.wallInputWh = wallInputWh
        self.batteryStoredWh = batteryStoredWh
        self.wasteHeatWh = wasteHeatWh
        self.peakBatteryTempC = peakBatteryTempC
        self.estimatedCost = estimatedCost
    }

    public var durationMinutes: Double {
        max(0, endedAt.timeIntervalSince(startedAt) / 60.0)
    }
}

// MARK: - ChargerProfileStore

public final class ChargerProfileStore: @unchecked Sendable {
    private let fileURL: URL
    public private(set) var profiles: [SavedChargerProfile] = []
    private var lastDiskSave: Date?
    public private(set) var diskWriteCount: Int = 0

    public init(directoryURL: URL? = nil) {
        let dir = directoryURL ?? Self.defaultDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("profiles.json")
        load()
    }

    public static func defaultDirectory() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let voltDir = base.appendingPathComponent("VoltScope", isDirectory: true)
        let legacyDir = base.appendingPathComponent("ChargerScope", isDirectory: true)
        try? fm.createDirectory(at: voltDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: legacyDir.path) {
            for filename in ["profiles.json", "sessions.json", "battery-history.json"] {
                let src = legacyDir.appendingPathComponent(filename)
                let dst = voltDir.appendingPathComponent(filename)
                if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) {
                    try? fm.copyItem(at: src, to: dst)
                }
            }
        }
        return voltDir
    }

    public static func fingerprint(for snapshot: ChargerSnapshot) -> String? {
        guard snapshot.isExternalConnected, let ad = snapshot.adapter, ad.watts > 0 else { return nil }
        let pdos = (snapshot.activePortController?.rawPDOs ?? []).filter { $0 != 0 }
        let pdoSig = pdos.map { String(format: "%08X", $0) }.joined(separator: "-")
        let base = [
            ad.serialString ?? "",
            ad.adapterID.map(String.init) ?? "",
            ad.manufacturer ?? "",
            ad.name ?? "",
            "\(ad.watts)W",
            String(format: "%08X", ad.familyCode),
            pdoSig
        ].joined(separator: "|")
        // Simple stable FNV-1a 64-bit hash so raw serials aren't used as IDs
        var hash: UInt64 = 14695981039346656037
        for b in base.utf8 {
            hash ^= UInt64(b)
            hash &*= 1099511628211
        }
        return String(format: "chg-%016llx", hash)
    }

    @discardableResult
    public func record(snapshot: ChargerSnapshot, score: ChargerScoreReport, stressVerdict: StressTestVerdict? = nil) -> SavedChargerProfile? {
        guard let fp = Self.fingerprint(for: snapshot), let ad = snapshot.adapter else { return nil }
        let pdos = snapshot.activePortController?.decodedPDOs ?? []
        let activeFed = snapshot.activePortController.flatMap { pc in
            snapshot.fedDetails.first { $0.portIndex == pc.portIndex }
        } ?? snapshot.fedDetails.first { $0.externalConnected }
        let vid = (activeFed?.vendorID ?? 0) != 0 ? activeFed?.vendorID : nil
        let pid = (activeFed?.productID ?? 0) != 0 ? activeFed?.productID : nil
        let resolvedMfg = ad.manufacturer ?? vid.flatMap { USBVendorDatabase.vendorName(for: $0) }

        if let idx = profiles.firstIndex(where: { $0.id == fp }) {
            let existing = profiles[idx]
            var p = existing
            p.detectedName = ad.displayTitle
            p.manufacturer = resolvedMfg ?? p.manufacturer
            p.model = ad.model ?? p.model
            p.fwVersion = ad.fwVersion ?? p.fwVersion
            p.hwVersion = ad.hwVersion ?? p.hwVersion
            p.vendorID = vid ?? p.vendorID
            p.productID = pid ?? p.productID
            p.adapterPowerTier = ad.adapterPowerTier ?? p.adapterPowerTier
            p.watts = ad.watts
            p.familyName = ad.familyName
            p.lastScore = score.totalScore
            p.lastGrade = score.grade
            p.pdoCount = pdos.count
            p.hasProgrammablePDO = pdos.contains { $0.isProgrammable }
            p.hasEPR = pdos.contains { $0.isEPR }
            p.lastSeen = snapshot.timestamp
            if let sv = stressVerdict { p.lastStressVerdict = sv }
            profiles[idx] = p

            let meaningfulChange = existing.detectedName != p.detectedName
                || existing.manufacturer != p.manufacturer
                || existing.model != p.model
                || existing.fwVersion != p.fwVersion
                || existing.hwVersion != p.hwVersion
                || existing.vendorID != p.vendorID
                || existing.productID != p.productID
                || existing.adapterPowerTier != p.adapterPowerTier
                || existing.watts != p.watts
                || existing.familyName != p.familyName
                || existing.lastScore != p.lastScore
                || existing.lastGrade != p.lastGrade
                || existing.pdoCount != p.pdoCount
                || existing.hasProgrammablePDO != p.hasProgrammablePDO
                || existing.hasEPR != p.hasEPR
                || existing.lastStressVerdict != p.lastStressVerdict

            let staleDiskWrite = lastDiskSave.map { snapshot.timestamp.timeIntervalSince($0) >= 60 } ?? true
            if meaningfulChange || staleDiskWrite {
                save()
            }
            return p
        } else {
            let p = SavedChargerProfile(
                id: fp,
                customName: ad.displayTitle,
                detectedName: ad.displayTitle,
                manufacturer: resolvedMfg,
                model: ad.model,
                fwVersion: ad.fwVersion,
                hwVersion: ad.hwVersion,
                vendorID: vid,
                productID: pid,
                adapterPowerTier: ad.adapterPowerTier,
                watts: ad.watts,
                familyName: ad.familyName,
                lastScore: score.totalScore,
                lastGrade: score.grade,
                pdoCount: pdos.count,
                hasProgrammablePDO: pdos.contains { $0.isProgrammable },
                hasEPR: pdos.contains { $0.isEPR },
                lastSeen: snapshot.timestamp,
                timesConnected: 1,
                lastStressVerdict: stressVerdict
            )
            profiles.insert(p, at: 0)
            save()
            return p
        }
    }

    public func incrementConnectionCount(for fingerprint: String) {
        guard let idx = profiles.firstIndex(where: { $0.id == fingerprint }) else { return }
        profiles[idx].timesConnected += 1
        save()
    }

    public func rename(id: String, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        profiles[idx].customName = trimmed
        save()
    }

    public func delete(id: String) {
        profiles.removeAll { $0.id == id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SavedChargerProfile].self, from: data) else {
            profiles = []
            return
        }
        profiles = decoded
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(profiles) {
            try? data.write(to: fileURL, options: .atomic)
            lastDiskSave = Date()
            diskWriteCount += 1
        }
    }
}

// MARK: - ChargingSessionStore

public final class ChargingSessionStore: @unchecked Sendable {
    private let fileURL: URL
    public private(set) var sessions: [ChargingSessionRecord] = []

    public init(directoryURL: URL? = nil) {
        let dir = directoryURL ?? ChargerProfileStore.defaultDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("sessions.json")
        load()
    }

    public func add(_ record: ChargingSessionRecord) {
        sessions.insert(record, at: 0)
        if sessions.count > 200 {
            sessions.removeLast(sessions.count - 200)
        }
        save()
    }

    public func delete(id: UUID) {
        sessions.removeAll { $0.id == id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([ChargingSessionRecord].self, from: data) else {
            sessions = []
            return
        }
        sessions = decoded
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(sessions) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - Privacy-Safe Diagnostic Exporter (Default-ON Serial Redaction)

public enum DiagnosticReportExporter {
    public static func redact(_ snapshot: ChargerSnapshot) -> ChargerSnapshot {
        let redactedAdapter = snapshot.adapter.map { ad in
            AdapterSnapshot(
                watts: ad.watts,
                currentMa: ad.currentMa,
                voltageMv: ad.voltageMv,
                adapterID: ad.adapterID,
                familyCode: ad.familyCode,
                familyName: ad.familyName,
                name: ad.name,
                manufacturer: ad.manufacturer,
                serialString: ad.serialString != nil ? "[REDACTED]" : nil,
                model: ad.model,
                description: ad.description,
                fwVersion: ad.fwVersion,
                hwVersion: ad.hwVersion,
                adapterPowerTier: ad.adapterPowerTier,
                pmuConfigurationMa: ad.pmuConfigurationMa,
                isWireless: ad.isWireless,
                sharedSource: ad.sharedSource,
                usbHvcMenu: ad.usbHvcMenu,
                usbHvcIndex: ad.usbHvcIndex
            )
        }

        let redactedBattery = BatteryDeepSnapshot(
            socMacOS: snapshot.battery.socMacOS,
            socHardware: snapshot.battery.socHardware,
            designCapacityMah: snapshot.battery.designCapacityMah,
            nominalChargeCapacityMah: snapshot.battery.nominalChargeCapacityMah,
            rawMaxCapacityMah: snapshot.battery.rawMaxCapacityMah,
            rawCurrentCapacityMah: snapshot.battery.rawCurrentCapacityMah,
            voltageMv: snapshot.battery.voltageMv,
            amperageMa: snapshot.battery.amperageMa,
            instantAmperageMa: snapshot.battery.instantAmperageMa,
            batteryPowerMw: snapshot.battery.batteryPowerMw,
            cycleCount: snapshot.battery.cycleCount,
            designCycleCount: snapshot.battery.designCycleCount,
            temperatureC: snapshot.battery.temperatureC,
            virtualTemperatureC: snapshot.battery.virtualTemperatureC,
            idealCRate: snapshot.battery.idealCRate,
            deviceName: snapshot.battery.deviceName,
            serialNumber: snapshot.battery.serialNumber != nil ? "[REDACTED]" : nil,
            chemID: snapshot.battery.chemID,
            gasGaugeFirmwareVersion: snapshot.battery.gasGaugeFirmwareVersion,
            cellVendor: snapshot.battery.cellVendor,
            manufactureDate: snapshot.battery.manufactureDate,
            dateOfFirstUse: snapshot.battery.dateOfFirstUse,
            dailyMinSoc: snapshot.battery.dailyMinSoc,
            dailyMaxSoc: snapshot.battery.dailyMaxSoc,
            cellDisconnectCount: snapshot.battery.cellDisconnectCount,
            permanentFailureStatus: snapshot.battery.permanentFailureStatus,
            faultType: snapshot.battery.faultType,
            shutdownReason: snapshot.battery.shutdownReason,
            timeRemainingMin: snapshot.battery.timeRemainingMin,
            avgTimeToFullMin: snapshot.battery.avgTimeToFullMin,
            avgTimeToEmptyMin: snapshot.battery.avgTimeToEmptyMin,
            trueRemainingCapacityMah: snapshot.battery.trueRemainingCapacityMah,
            absoluteCapacityMah: snapshot.battery.absoluteCapacityMah,
            bootVoltageMv: snapshot.battery.bootVoltageMv,
            fullyCharged: snapshot.battery.fullyCharged,
            externalChargeCapable: snapshot.battery.externalChargeCapable,
            atCriticalLevel: snapshot.battery.atCriticalLevel,
            hasDeadBatteryBootData: snapshot.battery.hasDeadBatteryBootData,
            banks: snapshot.battery.banks,
            lifetime: snapshot.battery.lifetime
        )

        let redactedRaw = snapshot.rawEntries.map { entry in
            let lower = entry.key.lowercased()
            if lower.contains("serial") || lower.contains("uuid") {
                return RawRegistryEntry(source: entry.source, key: entry.key, value: "[REDACTED]")
            }
            return entry
        }

        return ChargerSnapshot(
            timestamp: snapshot.timestamp,
            macModel: snapshot.macModel,
            macProfile: snapshot.macProfile,
            isExternalConnected: snapshot.isExternalConnected,
            isCharging: snapshot.isCharging,
            adapter: redactedAdapter,
            allAdapters: snapshot.allAdapters.map { ad in
                AdapterSnapshot(
                    watts: ad.watts, currentMa: ad.currentMa, voltageMv: ad.voltageMv,
                    adapterID: ad.adapterID, familyCode: ad.familyCode, familyName: ad.familyName,
                    name: ad.name, manufacturer: ad.manufacturer,
                    serialString: ad.serialString != nil ? "[REDACTED]" : nil,
                    model: ad.model, description: ad.description,
                    fwVersion: ad.fwVersion, hwVersion: ad.hwVersion,
                    adapterPowerTier: ad.adapterPowerTier, pmuConfigurationMa: ad.pmuConfigurationMa,
                    isWireless: ad.isWireless,
                    sharedSource: ad.sharedSource, usbHvcMenu: ad.usbHvcMenu, usbHvcIndex: ad.usbHvcIndex
                )
            },
            bestAdapterIndex: snapshot.bestAdapterIndex,
            ports: snapshot.ports,
            portControllers: snapshot.portControllers,
            fedDetails: snapshot.fedDetails,
            telemetry: snapshot.telemetry,
            smcSensors: snapshot.smcSensors,
            chargerHealth: snapshot.chargerHealth,
            battery: redactedBattery,
            powerAssertions: snapshot.powerAssertions,
            thermalPressure: snapshot.thermalPressure,
            rawEntries: redactedRaw
        )
    }

    public static func exportJSON(snapshot: ChargerSnapshot, redactSerialNumbers: Bool = true) -> String {
        let target = redactSerialNumbers ? redact(snapshot) : snapshot
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(target), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public static func exportMarkdown(
        snapshot: ChargerSnapshot,
        score: ChargerScoreReport,
        intelligence: ChargingIntelligenceReport,
        redactSerialNumbers: Bool = true
    ) -> String {
        let snap = redactSerialNumbers ? redact(snapshot) : snapshot
        var lines: [String] = []
        lines.append("# VoltScope Diagnostic Report")
        lines.append("- **Timestamp**: \(ISO8601DateFormatter().string(from: snap.timestamp))")
        lines.append("- **Mac**: \(snap.macProfile.displayName) (`\(snap.macModel)`, target \(snap.macProfile.fastChargeTargetWatts) W)")
        lines.append("- **Serial Redaction**: \(redactSerialNumbers ? "Enabled" : "Disabled")")
        lines.append("")
        lines.append("## Charger & Score")
        if let ad = snap.adapter {
            lines.append("- **Adapter**: \(ad.displayTitle) (\(ad.watts) W, \(ad.familyName))")
            let metaParts = [
                ad.manufacturer.map { "Make: \($0)" },
                ad.model.map { "Model: \($0)" },
                ad.fwVersion.map { "FW: \($0)" },
                ad.hwVersion.map { "HW: \($0)" },
                ad.adapterPowerTier.map { "Tier: \($0)" },
                ad.pmuConfigurationMa.map { "PMU: \($0) mA" }
            ].compactMap { $0 }
            if !metaParts.isEmpty {
                lines.append("- **Metadata**: \(metaParts.joined(separator: " · "))")
            }
            lines.append("- **Serial**: \(ad.serialString ?? "Not reported")")
            lines.append("- **Score**: **\(score.totalScore)/100 (Grade \(score.grade.rawValue) · \(score.verificationStatus.rawValue))** — \(score.headline)")
            lines.append("- **Score Scope**: \(score.scopeDisclaimer)")
        } else {
            lines.append("- **Adapter**: Disconnected (Running on Battery)")
        }
        lines.append("- **Live Power**: Input `\(String(format: "%.1f W", snap.liveInputWatts))` · System `\(String(format: "%.1f W", snap.liveSystemLoadWatts))` · Battery `\(String(format: "%+.1f W", snap.liveBatteryWatts))`")
        if let eff = snap.telemetry.chargerEfficiencyPct, eff > 0 {
            lines.append("- **Mac Stage Efficiency**: `\(String(format: "%.1f%%", eff))`" + (snap.telemetry.adapterEfficiencyLossMw.map { String(format: " (Loss: %.1f W)", Double($0) / 1000.0) } ?? ""))
        }
        let hwFlags = USBPDDecoder.decodeChargingReasonDetails(
            slowReason: snap.chargerHealth.slowChargingReason,
            inhibitReason: snap.chargerHealth.chargerInhibitReason,
            notChargingReason: snap.chargerHealth.notChargingReason,
            ilimBackoff: snap.chargerHealth.hwIlimBackoffReason
        )
        if !hwFlags.isEmpty {
            lines.append("- **Hardware Charging Flags**: \(hwFlags.map(\.summary).joined(separator: "; "))")
        }
        lines.append("- **Bottleneck**: \(intelligence.bottleneck.title) — \(intelligence.bottleneck.detail)")
        lines.append("- **Phase**: \(intelligence.phase.rawValue) (`\(String(format: "%.2fC", intelligence.currentCRate))`)")
        lines.append("")
        lines.append("## Battery Deep Health")
        lines.append("- **SoC**: macOS \(snap.battery.socMacOS)% (Hardware: \(snap.battery.socHardware.map { "\($0)%" } ?? "N/A"))")
        lines.append("- **Health**: \(String(format: "%.1f%%", snap.battery.healthPercent)) (\(snap.battery.rawMaxCapacityMah) / \(snap.battery.designCapacityMah) mAh, \(snap.battery.cycleCount) cycles)")
        lines.append("- **Cell Imbalance**: \(snap.battery.cellImbalanceMv.map { "\($0) mV" } ?? "Not reported")")
        lines.append("- **Cell Vendor**: \(snap.battery.cellVendor ?? "Not reported") · Gas Gauge: \(snap.battery.deviceName ?? "Not reported")")
        if snap.smcSensors.available {
            let temps = snap.smcSensors.batteryTempsC.map { String(format: "%.1f°C", $0) }.joined(separator: " / ")
            lines.append("- **SMC Temps (TB0T–TB2T)**: \(temps.isEmpty ? "N/A" : temps)")
        }
        return lines.joined(separator: "\n")
    }
}
