import Foundation
import Testing
@testable import ChargerCore

@Suite("ChargerProfileStore & Privacy-Safe Redaction Tests")
struct ChargerProfileStoreTests {
    @Test("Fingerprinting, deduplication, rename, delete, and session persistence")
    func storePersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ChargerScopeTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ChargerProfileStore(directoryURL: tempDir)
        let profile = MacPowerProfile.lookup(modelIdentifier: "Mac14,9")
        let adapter = AdapterSnapshot(
            watts: 96, currentMa: 4690, voltageMv: 20000,
            adapterID: 42, familyCode: 0xE000400C, familyName: "MagSafe 3",
            name: "Apple 96W", manufacturer: "Apple Inc.", serialString: "SECRET_SN_12345"
        )
        let snap = ChargerSnapshot(
            macModel: "Mac14,9", macProfile: profile,
            isExternalConnected: true, isCharging: true, adapter: adapter,
            battery: BatteryDeepSnapshot(
                socMacOS: 60, designCapacityMah: 6000, rawMaxCapacityMah: 5500,
                rawCurrentCapacityMah: 3300, batteryPowerMw: 42500, cycleCount: 50,
                serialNumber: "BAT_SECRET_999", avgTimeToFullMin: 47
            ),
            rawEntries: [
                RawRegistryEntry(source: "AppleSmartBattery", key: "Serial", value: "BAT_SECRET_999"),
                RawRegistryEntry(source: "AppleSMC", key: "TB0T", value: "29.5 °C")
            ]
        )
        let score = ChargerScorer.evaluate(snapshot: snap)

        let p1 = store.record(snapshot: snap, score: score)
        let writesAfterFirst = store.diskWriteCount
        let p2 = store.record(snapshot: snap, score: score)
        #expect(p1 != nil)
        #expect(p1?.id == p2?.id)
        #expect(store.profiles.count == 1)
        // Dirty-check throttling prevents redundant disk writes on unchanged polls
        #expect(store.diskWriteCount == writesAfterFirst)

        if let id = p1?.id {
            store.rename(id: id, newName: "Desk MagSafe 96W")
            #expect(store.profiles.first?.customName == "Desk MagSafe 96W")
            store.delete(id: id)
            #expect(store.profiles.isEmpty)
        }

        // Session store
        let sessionStore = ChargingSessionStore(directoryURL: tempDir)
        sessionStore.add(ChargingSessionRecord(
            chargerFingerprint: "chg-1", chargerName: "Desk 96W",
            startedAt: Date().addingTimeInterval(-1800), endedAt: Date(),
            startSoc: 30, endSoc: 78, peakInputWatts: 91.2,
            wallInputWh: 38.0, batteryStoredWh: 34.5, wasteHeatWh: 3.5,
            peakBatteryTempC: 35.2, estimatedCost: 0.007
        ))
        #expect(sessionStore.sessions.count == 1)

        // Default-ON Privacy-Safe Redaction preserves non-PII battery telemetry
        let redacted = DiagnosticReportExporter.redact(snap)
        #expect(redacted.battery.batteryPowerMw == 42500)
        #expect(redacted.battery.avgTimeToFullMin == 47)
        let json = DiagnosticReportExporter.exportJSON(snapshot: snap, redactSerialNumbers: true)
        #expect(!json.contains("SECRET_SN_12345"))
        #expect(!json.contains("BAT_SECRET_999"))
        #expect(json.contains("[REDACTED]"))
        #expect(json.contains("42500"))
    }

    @Test("PowerTelemetryMonitor retains non-zero session Wh when finalizing on unplug")
    @MainActor
    func sessionEnergyPersistsAcrossUnplug() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("SessionWhTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let profileStore = ChargerProfileStore(directoryURL: tempDir)
        let sessionStore = ChargingSessionStore(directoryURL: tempDir)
        let historyStore = BatteryHistoryStore(directoryURL: tempDir)
        let monitor = PowerTelemetryMonitor(
            profileStore: profileStore,
            sessionStore: sessionStore,
            batteryHistoryStore: historyStore
        )

        let profile = MacPowerProfile.lookup(modelIdentifier: "Mac14,9")
        let adapter = AdapterSnapshot(watts: 96, currentMa: 4800, voltageMv: 20000, familyCode: 0xE000400C, familyName: "MagSafe 3", name: "Apple 96W")
        let t0 = Date()
        let makeSnap: (Date, Bool, Int) -> ChargerSnapshot = { ts, connected, soc in
            ChargerSnapshot(
                timestamp: ts, macModel: "Mac14,9", macProfile: profile,
                isExternalConnected: connected, isCharging: connected,
                adapter: connected ? adapter : nil,
                smcSensors: connected
                    ? SMCSensorSnapshot(available: true, dcInWatts: 72.0, systemTotalWatts: 18.0, dcInVolts: 20.0, dcInAmps: 3.6)
                    : SMCSensorSnapshot(available: true, dcInWatts: 0, systemTotalWatts: 18.0),
                battery: BatteryDeepSnapshot(
                    socMacOS: soc, designCapacityMah: 6000, nominalChargeCapacityMah: 5400,
                    rawMaxCapacityMah: 5400, rawCurrentCapacityMah: 2700,
                    voltageMv: 11800, instantAmperageMa: connected ? 4500 : -1500, cycleCount: 100
                )
            )
        }

        // Simulate 4 samples 20s apart (80s total session >= 60s threshold), then unplug
        monitor.ingest(makeSnap(t0, true, 50))
        monitor.ingest(makeSnap(t0.addingTimeInterval(20), true, 51))
        monitor.ingest(makeSnap(t0.addingTimeInterval(40), true, 52))
        monitor.ingest(makeSnap(t0.addingTimeInterval(60), true, 53))
        monitor.ingest(makeSnap(t0.addingTimeInterval(80), true, 54))
        monitor.ingest(makeSnap(t0.addingTimeInterval(82), false, 54))

        #expect(monitor.savedSessions.count == 1)
        let saved = monitor.savedSessions.first!
        #expect(saved.wallInputWh > 1.0)
        #expect(saved.batteryStoredWh > 0.5)
        #expect(saved.startSoc == 50)
        #expect(saved.endSoc == 54)

        // First-time charger connection must count as 1x, and reconnecting increments to 2x
        #expect(monitor.savedProfiles.first?.timesConnected == 1)
        monitor.ingest(makeSnap(t0.addingTimeInterval(90), true, 54))
        #expect(monitor.savedProfiles.first?.timesConnected == 2)
    }

    @Test("SavedChargerProfile preserves FW/HW/Model metadata and decodes legacy JSON")
    func savedProfileMetadataAndVendorDB() throws {
        let legacyJSON = """
        {
            "id": "chg-legacy",
            "customName": "Old Profile",
            "detectedName": "65W USB-C",
            "manufacturer": "Anker",
            "watts": 65,
            "familyName": "USB-C PD",
            "lastScore": 85,
            "lastGrade": "A",
            "pdoCount": 5,
            "hasProgrammablePDO": true,
            "hasEPR": false,
            "lastSeen": 0,
            "timesConnected": 3
        }
        """
        let decoded = try JSONDecoder().decode(SavedChargerProfile.self, from: Data(legacyJSON.utf8))
        #expect(decoded.id == "chg-legacy")
        #expect(decoded.fwVersion == nil)
        #expect(decoded.model == nil)

        #expect(USBVendorDatabase.vendorName(for: 0x32AC) == "Framework Computer")
        #expect(USBVendorDatabase.isPDControllerChipVendor(0x04B4) == true)
        #expect(USBVendorDatabase.isPDControllerChipVendor(0x05AC) == false)
    }
}
