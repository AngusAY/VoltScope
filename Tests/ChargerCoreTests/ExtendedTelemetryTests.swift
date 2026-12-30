import Foundation
import Testing
@testable import ChargerCore

@Suite("ChargerScope 2.0 Extended Telemetry Tests")
struct ExtendedTelemetryTests {
    @Test("PowerLogReader parses 24h usage history bars, sleep drain & power policy")
    func powerLogAndPolicyParsing() {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let now = Date()
        let t1 = df.string(from: now.addingTimeInterval(-6 * 3600))
        let t2 = df.string(from: now.addingTimeInterval(-5 * 3600))
        let t3 = df.string(from: now.addingTimeInterval(-2 * 3600))
        let t4 = df.string(from: now.addingTimeInterval(-1 * 3600))

        let sampleLog = """
        \(t1) Assertions Summary- [System: PrevIdle] Using Batt(Charge: 92)
        \(t2) Sleep Entering Sleep state due to 'Idle Sleep': Using Batt (Charge:90%)
        \(t3) DarkWake DarkWake from Deep Idle [CDN] : due to EC.RTC/Maintenance
        \(t4) Wake Wake from Deep Idle [CDNVA] : due to EC.LidOpen/Lid Open Using Batt (Charge:84%)
        """

        let parsed = PowerLogReader.parsePowerLog(sampleLog, currentSoc: 80, isOnAC: true, now: now, bucketCount: 48)
        #expect(parsed.buckets.count == 48)
        #expect(parsed.buckets.last?.socPercent == 80)
        #expect(parsed.buckets.last?.isOnAC == true)
        #expect(parsed.sleepEvents.count == 1)
        #expect(parsed.sleepEvents.first?.drainPercent == 6)
        #expect(parsed.sleepEvents.first?.darkWakeCount == 1)

        let custom = """
        Battery Power:
         lowpowermode 1
         powernap 0
         hibernatemode 3
         displaysleep 2
        AC Power:
         lowpowermode 0
         powernap 1
         displaysleep 10
         womp 1
        """
        let batt = " -InternalBattery-0\t45%; charging; 2:15 remaining present: true"
        let policy = PowerLogReader.parsePowerPolicy(customOutput: custom, battOutput: batt)
        #expect(policy.lowPowerModeBattery == true)
        #expect(policy.lowPowerModeAC == false)
        #expect(policy.powerNapAC == true)
        #expect(policy.wakeOnNetworkAC == true)
        #expect(policy.pmsetTimeRemainingText == "2:15")
    }

    @Test("CableAndUSBReader decodes 240W EPR 40Gbps eMarker VDOs and integer IOPort orientation/pins")
    func cableEMarkerAndPins() {
        // IDHeader: Passive Cable (3 << 27), Apple VID (0x05AC)
        let idHeader: UInt32 = (3 << 27) | 0x05AC
        let certXID: UInt32 = 0x00012345
        let productVDO: UInt32 = (0x7201 << 16) | 0x0100
        // CableVDO1: 50V EPR (3 << 9), 5A (2 << 5), USB4 Gen3 40Gbps (3), latency 2 (1-2m)
        let cableVDO1: UInt32 = (2 << 13) | (3 << 9) | (2 << 5) | 3

        let info = CableAndUSBReader.decodeCableEMarkerVDOs(
            portName: "Port-USB-C@1",
            sopRevision: 3,
            idHeaderVDO: idHeader,
            certStatVDO: certXID,
            productVDO: productVDO,
            cableVDO1: cableVDO1
        )
        #expect(info.hasEMarker == true)
        #expect(info.isUSBIFCertified == true)
        #expect(info.vendorName == "Apple Inc.")
        #expect(info.maxCurrentA == 5)
        #expect(info.maxVoltageV == 50)
        #expect(info.maxWatts == 240)
        #expect(info.ratedSpeedLabel.contains("40 Gbps"))
        #expect(info.lengthHint.contains("1–2 m"))

        // Integer orientation & pin roles
        #expect(CableAndUSBReader.decodePlugOrientation(NSNumber(value: 0)) == "Unplugged")
        #expect(CableAndUSBReader.decodePlugOrientation(NSNumber(value: 1)) == "CC1 (Normal)")
        #expect(CableAndUSBReader.decodePlugOrientation(NSNumber(value: 2)) == "CC2 (Flipped)")
        #expect(CableAndUSBReader.decodePinRole(NSNumber(value: 0)) == "Idle")
        #expect(CableAndUSBReader.decodePinRole(NSNumber(value: 3)) == "Alt/DP TX")

        // PD 2.0 eMarker must clamp reserved voltage bits 10..9 to 20V
        let pd2Info = CableAndUSBReader.decodeCableEMarkerVDOs(
            portName: "Port-USB-C@1",
            sopRevision: 2,
            idHeaderVDO: idHeader,
            certStatVDO: certXID,
            productVDO: productVDO,
            cableVDO1: cableVDO1
        )
        #expect(pd2Info.maxVoltageV == 20)
        #expect(pd2Info.maxCurrentA == 5)
        #expect(pd2Info.maxWatts == 100)

        // CablePortAdvisor must trust verified 240W eMarker even on a 60W brick (no false cable bottleneck)
        let profile = MacPowerProfile.lookup(modelIdentifier: "Mac14,9")
        let port = PortHardwareSnapshot(id: "Port-USB-C@1", name: "Port-USB-C@1", portType: "USB-C", active: true, hasActivePowerIn: true, plugOrientation: "CC1 (Normal)")
        let snap60 = ChargerSnapshot(
            macModel: "Mac14,9", macProfile: profile, isExternalConnected: true, isCharging: true,
            adapter: AdapterSnapshot(watts: 60, currentMa: 3000, voltageMv: 20000, familyCode: 0xE000400A, familyName: "USB-C PD"),
            ports: [port]
        )
        let advice = CablePortAdvisor.analyze(snapshot: snap60, cableEMarkers: [info])
        #expect(advice.isBottlenecked == false)
        #expect(advice.estimatedCurrentRatingA == 5)
        #expect(advice.cableTier.contains("240W"))
    }

    @Test("BatteryHistoryStore logs daily wear and estimates cycles to 80%")
    func batteryHistoryStore() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("BatHist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = BatteryHistoryStore(directoryURL: dir)
        let profile = MacPowerProfile.lookup(modelIdentifier: "Mac14,9")
        let snap = ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: profile,
            isExternalConnected: true,
            isCharging: true,
            adapter: nil,
            battery: BatteryDeepSnapshot(
                socMacOS: 70, designCapacityMah: 6000, nominalChargeCapacityMah: 5400,
                rawMaxCapacityMah: 5400, rawCurrentCapacityMah: 3780, cycleCount: 200
            )
        )
        store.recordDaily(snapshot: snap, avgWeightedRaMOhm: 72.0)
        store.recordDaily(snapshot: snap, avgWeightedRaMOhm: 72.0)
        #expect(store.entries.count == 1)
        // 90% health at 200 cycles => 0.05%/cycle => 200 cycles remaining to 80%
        let est = store.estimatedCyclesTo80Percent(currentCycleCount: 200, currentHealthPercent: 90.0)
        #expect(est == 200)

        // Add a second daily record 10 cycles later with 1.0% wear (0.1%/cycle slope -> 90 cycles from 89% to 80%)
        let laterSnap = ChargerSnapshot(
            timestamp: Date().addingTimeInterval(86400 * 5),
            macModel: "Mac14,9",
            macProfile: profile,
            isExternalConnected: true,
            isCharging: true,
            adapter: nil,
            battery: BatteryDeepSnapshot(
                socMacOS: 70, designCapacityMah: 6000, nominalChargeCapacityMah: 5340,
                rawMaxCapacityMah: 5340, rawCurrentCapacityMah: 3738, cycleCount: 210
            )
        )
        store.recordDaily(snapshot: laterSnap, avgWeightedRaMOhm: 73.0)
        #expect(store.entries.count == 2)
        let slopeEst = store.estimatedCyclesTo80Percent(currentCycleCount: 210, currentHealthPercent: 89.0)
        #expect(slopeEst == 90)
        #expect(store.exportCSV().contains("Date,CycleCount,MaxCapacityMah"))
    }

    @Test("ChargeLimiterController Heat Protection pauses charging above threshold")
    func heatProtectionTransition() {
        let hp = HeatProtectionConfig(enabled: true, pauseTempC: 40.0, resumeTempC: 36.0)
        let evalHot = ChargeLimiterController.evaluateTransition(
            mode: .off,
            currentSoc: 50,
            isExternalConnected: true,
            currentlyInhibiting: false,
            currentlyForceDischarging: false,
            batteryTempC: 41.2,
            heatProtection: hp
        )
        #expect(evalHot.action == .enableChargeInhibit)
        #expect(evalHot.nextInhibitingState == true)

        let evalWarm = ChargeLimiterController.evaluateTransition(
            mode: .off,
            currentSoc: 50,
            isExternalConnected: true,
            currentlyInhibiting: true,
            currentlyForceDischarging: false,
            batteryTempC: 37.5,
            heatProtection: hp,
            inhibitedByHeatProtection: true
        )
        #expect(evalWarm.action == .none)
        #expect(evalWarm.nextInhibitingState == true)

        // Cooling below resumeTempC while under an 80% sailing limit at 77% SoC must resume charging
        let evalCooled = ChargeLimiterController.evaluateTransition(
            mode: .limit(targetPct: 80, sailingDelta: 5),
            currentSoc: 77,
            isExternalConnected: true,
            currentlyInhibiting: true,
            currentlyForceDischarging: false,
            batteryTempC: 35.5,
            heatProtection: hp,
            inhibitedByHeatProtection: true
        )
        #expect(evalCooled.action == .disableChargeInhibit)
        #expect(evalCooled.nextInhibitingState == false)

        // Persistence & hardware reconciliation across relaunch
        let suiteName = "ChargerScopeLimiterTest-\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let c1 = ChargeLimiterController(isOptInEnabled: true, mode: nil, defaults: testDefaults)
        c1.configuredTargetPct = 75
        c1.configuredSailingDelta = 10
        c1.mode = .limit(targetPct: 75, sailingDelta: 10)

        let c2 = ChargeLimiterController(isOptInEnabled: true, mode: nil, defaults: testDefaults)
        #expect(c2.configuredTargetPct == 75)
        #expect(c2.configuredSailingDelta == 10)
        #expect(c2.mode == .limit(targetPct: 75, sailingDelta: 10))

        let chieActiveSnap = ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: MacPowerProfile.lookup(modelIdentifier: "Mac14,9"),
            isExternalConnected: true,
            isCharging: false,
            adapter: nil,
            smcSensors: SMCSensorSnapshot(available: true, chieRaw: 0x08)
        )
        c2.reconcileWithHardware(snapshot: chieActiveSnap)
        #expect(c2.isCurrentlyForceDischarging == true)
        #expect(c2.hasActiveHardwareOverride == true)

        // Executor rejects unknown subcommands safely
        let badCmd = SMCHelperCommandExecutor.execute(args: ["write-arbitrary-key"])
        #expect(badCmd.exitCode == 2)
    }

    @Test("Active port strictly binds to active USB-C port and ignores stale cached MagSafe/other RDOs")
    func activePortBindingNoFalseMagSafe() {
        let profile = MacPowerProfile.lookup(modelIdentifier: "Mac14,9")
        let ports = [
            PortHardwareSnapshot(id: "Port-MagSafe 3@1", name: "Port-MagSafe 3@1", portType: "MagSafe 3", active: false, plugOrientation: "Unplugged"),
            PortHardwareSnapshot(id: "Port-USB-C@1", name: "Port-USB-C@1", portType: "USB-C", active: false, plugOrientation: "Unplugged"),
            PortHardwareSnapshot(id: "Port-USB-C@2", name: "Port-USB-C@2", portType: "USB-C", active: true, plugOrientation: "CC2 (Flipped)", transportsActive: ["CC"]),
            PortHardwareSnapshot(id: "Port-USB-C@3", name: "Port-USB-C@3", portType: "USB-C", active: false, plugOrientation: "Unplugged")
        ]
        // Simulate macOS retaining cached RDOs on Port #1 and Port #4 (MagSafe) while live charger is on USB-C@2 (Port #2)
        let pcs = [
            PortControllerSnapshot(portIndex: 0, rawPDOs: [0x0801912C], decodedPDOs: [USBPDDecoder.decodePDO(0x0801912C, position: 1)], nPDOs: 1, nEprPDOs: 0, activeContractRdoRaw: 0x11000000, activeContractRdo: nil),
            PortControllerSnapshot(portIndex: 1, rawPDOs: [0x0006412C], decodedPDOs: [USBPDDecoder.decodePDO(0x0006412C, position: 1)], nPDOs: 1, nEprPDOs: 0, activeContractRdoRaw: 0x4784B1D6, activeContractRdo: nil),
            PortControllerSnapshot(portIndex: 2, rawPDOs: [], decodedPDOs: [], nPDOs: 0, nEprPDOs: 0, activeContractRdoRaw: 0, activeContractRdo: nil),
            PortControllerSnapshot(portIndex: 3, rawPDOs: [0x000641D5], decodedPDOs: [USBPDDecoder.decodePDO(0x000641D5, position: 4)], nPDOs: 4, nEprPDOs: 0, activeContractRdoRaw: 0x410755D5, activeContractRdo: nil)
        ]

        // Plugged into USB-C@2 -> must bind to Port #2 (index 1), NOT MagSafe (index 3) or Port #1 (index 0)
        let plugged = ChargerSnapshot(
            macModel: "Mac14,9", macProfile: profile, isExternalConnected: true, isCharging: true,
            adapter: AdapterSnapshot(watts: 60, currentMa: 3000, voltageMv: 20000, familyCode: 0xE000400A, familyName: "USB-C PD"),
            ports: ports, portControllers: pcs
        )
        #expect(plugged.activePowerPort?.name == "Port-USB-C@2")
        #expect(plugged.activePortController?.portIndex == 1)
        #expect(plugged.isPortControllerLive(1) == true)
        #expect(plugged.isPortControllerLive(0) == false)
        #expect(plugged.isPortControllerLive(3) == false)

        // Unplugged -> activePowerPort and activePortController must be nil despite cached RDOs
        let unpluggedPorts = ports.map {
            PortHardwareSnapshot(id: $0.id, name: $0.name, portType: $0.portType, active: false, plugOrientation: "Unplugged")
        }
        let unplugged = ChargerSnapshot(
            macModel: "Mac14,9", macProfile: profile, isExternalConnected: false, isCharging: false,
            adapter: nil, ports: unpluggedPorts, portControllers: pcs
        )
        #expect(unplugged.activePowerPort == nil)
        #expect(unplugged.activePortController == nil)
        #expect(unplugged.isPortControllerLive(1) == false)
        #expect(unplugged.isPortControllerLive(3) == false)
    }

    @Test("Hardware FET/PDst port binding, per-port Power In, real-time SMC priority, and ISO8601 SMC capability JSON decode")
    func hardwareAccuracyAndISO8601ProbeDecode() throws {
        let profile = MacPowerProfile.lookup(modelIdentifier: "Mac14,9")
        // Simulate SSD active on USB-C@1 + Charger active on USB-C@2 (hasActivePowerIn: true),
        // while macOS maps the live charging controller to PortControllerInfo[0] (FetStatus=12, PDst=5).
        let ports = [
            PortHardwareSnapshot(id: "Port-USB-C@1", name: "Port-USB-C@1", portType: "USB-C", active: true, hasActivePowerIn: false, plugOrientation: "CC1 (Normal)", transportsActive: ["USB3"]),
            PortHardwareSnapshot(id: "Port-USB-C@2", name: "Port-USB-C@2", portType: "USB-C", active: true, hasActivePowerIn: true, plugOrientation: "CC1 (Normal)", transportsActive: ["CC"])
        ]
        let pdo60 = USBPDDecoder.decodePDO(0x0006412C, position: 4)
        let rdo60 = USBPDDecoder.decodeRDO(0x4784B1D6, pdos: [pdo60])
        let pcs = [
            PortControllerSnapshot(portIndex: 0, rawPDOs: [0x0006412C], decodedPDOs: [pdo60], nPDOs: 4, nEprPDOs: 0, activeContractRdoRaw: 0x4784B1D6, activeContractRdo: rdo60, fetStatus: 12, pdState: 5),
            PortControllerSnapshot(portIndex: 1, rawPDOs: [0x0006412C], decodedPDOs: [pdo60], nPDOs: 4, nEprPDOs: 0, activeContractRdoRaw: 0, activeContractRdo: nil, fetStatus: 0, pdState: 0)
        ]

        // Real-time SMC + InstantAmperage must override stale 60s PowerTelemetryData=0 and NOT report settling while charging!
        let snap = ChargerSnapshot(
            macModel: "Mac14,9", macProfile: profile,
            isExternalConnected: true, isCharging: true,
            adapter: AdapterSnapshot(watts: 60, currentMa: 3000, voltageMv: 20000, familyCode: 0xE000400A, familyName: "USB-C PD"),
            bestAdapterIndex: 0,
            ports: ports,
            portControllers: pcs,
            telemetry: LivePowerTelemetry(systemPowerInMw: 0, systemLoadMw: 32000, batteryPowerMw: -32000),
            smcSensors: SMCSensorSnapshot(available: true, dcInWatts: 56.4, systemTotalWatts: 26.5, dcInVolts: 18.94, dcInAmps: 2.98),
            battery: BatteryDeepSnapshot(
                socMacOS: 41, designCapacityMah: 6075, nominalChargeCapacityMah: 4743,
                rawMaxCapacityMah: 4593, rawCurrentCapacityMah: 1827,
                voltageMv: 11810, instantAmperageMa: 2602, batteryPowerMw: 30729, cycleCount: 670
            )
        )

        #expect(snap.activePowerPort?.name == "Port-USB-C@2")
        #expect(snap.activePortController?.portIndex == 0)
        #expect(snap.portControllerIndex(for: ports[1]) == 0)
        #expect(snap.portControllerIndex(for: ports[0]) == 1)
        #expect(snap.isPortControllerLive(0) == true)
        #expect(snap.isPortControllerLive(1) == false)
        #expect(snap.isPowerTelemetrySettling == false)
        #expect(abs(snap.liveInputWatts - 56.4) < 0.05)
        #expect(abs(snap.liveSystemLoadWatts - 26.5) < 0.05)
        #expect(abs(snap.liveBatteryWatts - 30.73) < 0.1)

        // Verify ISO-8601 encoded SMC capabilities decode cleanly (fixes privileged probe bug)
        let caps = SMCChargeControlCapabilities(
            runningAsRoot: true, probedAt: Date(), keys: [],
            supportsChargeInhibit: false, chargeInhibitKey: nil,
            supportsForceDischarge: true, supportsMagSafeLED: true,
            summary: "Root probe OK"
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(caps)
        let decoded = ChargeLimiterController.decodeCapabilitiesJSON(data)
        #expect(decoded?.runningAsRoot == true)
        #expect(decoded?.summary == "Root probe OK")
    }

    @Test("PowerLogReader handles >2500 noise lines, pre-cutoff anchor, uppercase BATT, Maintenance Sleep loops, and unlogged buckets")
    func powerLogFull24hAndUnloggedAccuracy() {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let now = Date()

        // 1. Pre-cutoff anchor (25h ago) + 3,000 assertion noise lines + uppercase Using BATT + Maintenance Sleep loop
        var lines: [String] = []
        lines.append("\(df.string(from: now.addingTimeInterval(-25 * 3600))) Assertions Summary- Using AC(Charge: 35)")
        lines.append("\(df.string(from: now.addingTimeInterval(-22 * 3600))) Assertions Summary- Using AC(Charge: 95)")
        lines.append("\(df.string(from: now.addingTimeInterval(-10 * 3600))) Sleep Entering Sleep state due to 'Idle Sleep': Using Batt (Charge:88%)")
        lines.append("\(df.string(from: now.addingTimeInterval(-8 * 3600))) DarkWake DarkWake from Deep Idle : due to EC.RTC Using BATT (Charge:86%)")
        lines.append("\(df.string(from: now.addingTimeInterval(-7.9 * 3600))) Sleep Entering Sleep state due to 'Maintenance Sleep': Using Batt (Charge:86%) 4 secs")
        lines.append("\(df.string(from: now.addingTimeInterval(-4 * 3600))) Wake Wake from Deep Idle : due to EC.LidOpen Using BATT (Charge:82%)")
        // Inject 3,000 recent assertion noise lines to prove no 2,500-line truncation
        let noiseTime = df.string(from: now.addingTimeInterval(-30 * 60))
        for i in 0..<3000 {
            lines.append("\(noiseTime) Assertions PID \(i)(cloudd) Created SystemIsActive")
        }

        let parsed = PowerLogReader.parsePowerLog(lines.joined(separator: "\n"), currentSoc: 60, isOnAC: false, now: now, bucketCount: 48)
        #expect(parsed.buckets.count == 48)
        // Earliest bucket (-23.5h) must reflect the true pre-cutoff AC charging ramp, NOT 60% On Battery!
        #expect(parsed.buckets[0].hasData == true)
        #expect(parsed.buckets[0].isOnAC == true)
        #expect(parsed.buckets[0].socPercent >= 35 && parsed.buckets[0].socPercent <= 80)
        // Overnight sleep session must survive intermediate Maintenance Sleep and preserve full 6% drain (88 -> 82)
        #expect(parsed.sleepEvents.count == 1)
        #expect(parsed.sleepEvents.first?.drainPercent == 6)
        #expect(parsed.sleepEvents.first?.darkWakeCount == 1)

        // 2. Log with only recent 2h data must mark earlier 22h buckets as hasData == false (never fake 100%)
        let sparseLog = "\(df.string(from: now.addingTimeInterval(-2 * 3600))) Assertions Summary- Using Batt(Charge: 100)"
        let sparse = PowerLogReader.parsePowerLog(sparseLog, currentSoc: 70, isOnAC: false, now: now, bucketCount: 48)
        #expect(sparse.buckets.first?.hasData == false)
        #expect(sparse.buckets.last?.hasData == true)
        #expect(sparse.buckets.last?.socPercent == 70)
    }

    @Test("MenuBarConfig presets, serialization, legacy migration, and PPS 45W accuracy")
    func menuBarConfigAndPPSAccuracy() {
        // Legacy migration
        let migrated = MenuBarConfig.decode(from: "", legacyFormat: "gradeAndWatts")
        #expect(migrated.enabledMetrics == [.grade, .watts])
        #expect(migrated.iconStyle == .batteryGauge)

        // JSON round-trip with AC/Battery split profiles + popover ordering
        var cfg = MenuBarConfig.proBench
        cfg.popover.setEnabled(.fans, true)
        cfg.popover.width = .wide
        cfg.popover.density = .compact
        let roundTrip = MenuBarConfig.decode(from: cfg.encodedJSON())
        #expect(roundTrip == cfg)
        #expect(roundTrip.separateBatteryProfile == true)
        #expect(roundTrip.popover.isEnabled(.fans) == true)
        #expect(roundTrip.popover.width == .wide)

        // v1 flat JSON migration preserves icon style and popover toggles seamlessly
        let v1JSON = #"{"popoverSections":{"showPowerAndTime":true,"showFans":false,"showTopProcesses":true,"showBatteryHealth":true,"showChargeLimiter":true,"showPowerAdapter":true,"showUsageHistory":true},"enabledMetrics":["watts","soc"],"powerMode":"auto","separator":"space","layoutStyle":"singleLine","wattsDecimals":0,"iconStyle":"batteryPercentInside","monospacedFont":true,"colorMode":"monochrome"}"#
        let migratedV1 = MenuBarConfig.decode(from: v1JSON)
        #expect(migratedV1.iconStyle == .batteryPercentInside)
        #expect(migratedV1.popover.isEnabled(.usageHistory) == true)
        #expect(migratedV1.popover.isEnabled(.fans) == false)

        // Tagged bench readout + fan RPM formatting
        let bench = MenuBarConfig(
            iconStyle: .powerSparkline,
            enabledMetrics: [.watts, .fanRPM, .soc],
            powerMode: .auto,
            wattsDecimals: 1,
            separator: .dot,
            layoutStyle: .tagged
        )
        let profile = MacPowerProfile.lookup(modelIdentifier: "Mac14,9")
        let snap = ChargerSnapshot(
            macModel: "Mac14,9", macProfile: profile, isExternalConnected: true, isCharging: true,
            adapter: AdapterSnapshot(watts: 96, currentMa: 4800, voltageMv: 20000, familyCode: 0xE000400A, familyName: "USB-C PD"),
            smcSensors: SMCSensorSnapshot(available: true, batteryTemp0C: 32.0, dcInWatts: 56.4, systemTotalWatts: 20.0, dcInVolts: 20.0, dcInAmps: 2.82),
            battery: BatteryDeepSnapshot(socMacOS: 49, designCapacityMah: 6000, rawMaxCapacityMah: 5400, rawCurrentCapacityMah: 2646, cycleCount: 100)
        )
        let score = ChargerScorer.evaluate(snapshot: snap)
        let intel = ChargingIntelligenceAnalyzer().analyze(snapshot: snap)
        let formatted = cfg.formattedText(snapshot: snap, score: score, intelligence: intel, powerPolicy: .empty, peakTempC: 32.0)
        #expect(formatted.contains("56.4W"))
        #expect(formatted.contains("49%"))
        #expect(formatted.contains("20.0V/2.8A"))

        let benchText = bench.formattedText(
            snapshot: snap, score: score, intelligence: intel, powerPolicy: .empty, peakTempC: 32.0,
            fans: [SMCFanReading(index: 0, name: "Left Fan", currentRPM: 2450, minRPM: 0, maxRPM: 6000)]
        )
        #expect(benchText.contains("IN 56.4W"))
        #expect(benchText.contains("2450RPM"))

        // Samsung Galaxy Ultra 45W SFC 2.0 requires 11V @ >=4A PPS, not 3A PPS
        let pps3A = USBPDDecoder.decodePDO(0xC0DC213C, position: 5) // 3.3-11V @ 3.0A
        let fixed65W = USBPDDecoder.decodePDO(0x00064145, position: 4) // 20V @ 3.25A (65W)
        let compat3A = DeviceCompatibilityMatrix.evaluate(pdos: [fixed65W, pps3A], negotiatedWatts: 65)
        let galaxy3A = compat3A.first { $0.deviceName.contains("Galaxy") }
        #expect(galaxy3A?.verdict == "Standard")

        // 3.3-11V @ 5.0A PPS: maxV=110 (0x6E << 17), minV=33 (0x21 << 8), maxA=100 (0x64)
        let pps5A = USBPDDecoder.decodePDO((0b1100 << 28) | (110 << 17) | (33 << 8) | 100, position: 5)
        let compat5A = DeviceCompatibilityMatrix.evaluate(pdos: [fixed65W, pps5A], negotiatedWatts: 65)
        let galaxy5A = compat5A.first { $0.deviceName.contains("Galaxy") }
        #expect(galaxy5A?.verdict == "Fast Charge")
    }

    @Test("CableAndUSBReader aggregates AppleUSBHostPort HS+SS companions into per-port power limits and error health")
    func usbHostPortHealthAggregation() {
        let hsProps: [String: Any] = [
            "PortType": NSNumber(value: 2),
            "usb-c-port-number": Data([1, 0, 0, 0]),
            "kUSBWakePortCurrentLimit": NSNumber(value: 3000),
            "kUSBSleepPortCurrentLimit": NSNumber(value: 3000),
            "port-statistics": [
                "kPortStatConnectCount": NSNumber(value: 4),
                "kPortStatOverCurrentCount": NSNumber(value: 0),
                "kPortStatUSB3LinkFailureCount": NSNumber(value: 0),
                "kPortStatEnumerationFailureCount": NSNumber(value: 1),
                "kPortStatAddressFailureCount": NSNumber(value: 0),
                "kPortStatRemoteWakeCount": NSNumber(value: 2),
                "kPortStatPowerStateTime": [
                    "kPowerStateOn": "1200ms (12%)",
                    "kPowerStateSuspended": "3800ms (38%)",
                    "kPowerStateOff": "5000ms (50%)"
                ]
            ]
        ]
        let ssProps: [String: Any] = [
            "PortType": NSNumber(value: 2),
            "usb-c-port-number": Data([1, 0, 0, 0]),
            "kUSBWakePortCurrentLimit": NSNumber(value: 3000),
            "kUSBSleepPortCurrentLimit": NSNumber(value: 3000),
            "port-statistics": [
                "kPortStatConnectCount": NSNumber(value: 3),
                "kPortStatOverCurrentCount": NSNumber(value: 0),
                "kPortStatUSB3LinkFailureCount": NSNumber(value: 2),
                "kPortStatEnumerationFailureCount": NSNumber(value: 0),
                "kPortStatAddressFailureCount": NSNumber(value: 0)
            ]
        ]
        let ports = CableAndUSBReader.parseUSBHostPortHealth(entries: [("hs", hsProps), ("ss", ssProps)])
        #expect(ports.count == 1)
        #expect(ports[0].portLabel == "USB-C@1")
        #expect(ports[0].wakeCurrentLimitMa == 3000)
        #expect(abs(ports[0].maxOutputWatts - 15.0) < 0.01)
        #expect(ports[0].connectCount == 7)
        #expect(ports[0].usb3LinkFailureCount == 2)
        #expect(ports[0].enumerationFailureCount == 1)
        #expect(ports[0].totalErrorCount == 3)
        #expect(ports[0].remoteWakeCount == 2)
        #expect(ports[0].powerStateSummary == "On 12% · Susp 38% · Off 50%")
    }

    @Test("SleepDrainAuditSummary ranks wake culprits and computes Wh loss")
    func sleepDrainAuditSummary() {
        let now = Date()
        let ev1 = SleepDrainEvent(
            sleepStart: now.addingTimeInterval(-8 * 3600),
            wakeEnd: now.addingTimeInterval(-2 * 3600),
            startSoc: 90,
            endSoc: 84,
            darkWakeCount: 3,
            wakeReason: "EC.LidOpen",
            darkWakeReasons: ["EC.RTC": 2, "Bluetooth": 1]
        )
        let ev2 = SleepDrainEvent(
            sleepStart: now.addingTimeInterval(-12 * 3600),
            wakeEnd: now.addingTimeInterval(-10 * 3600),
            startSoc: 95,
            endSoc: 93,
            darkWakeCount: 1,
            wakeReason: "EC.LidOpen",
            darkWakeReasons: ["EC.RTC": 1]
        )
        let summary = SleepDrainAuditSummary.summarize([ev1, ev2], fullPackWh: 70.0)
        #expect(summary.sessionCount == 2)
        #expect(summary.totalDrainPercent == 8)
        #expect(abs(summary.totalDrainWh - 5.6) < 0.05)
        #expect(abs(summary.averageDrainPerHour - 1.0) < 0.05)
        #expect(summary.totalDarkWakes == 4)
        #expect(summary.topWakeCulprits.first?.reason == "EC.RTC")
        #expect(summary.topWakeCulprits.first?.count == 3)
    }

    @Test("IOReport unit conversion and BatteryRuntimeProfile workload estimates")
    func ioReportUnitsAndRuntimeProfile() throws {
        #expect(abs((IOReportPowerReader.convertToJoules(value: 1_000_000, unit: "uJ") ?? 0) - 1.0) < 1e-6)
        #expect(abs((IOReportPowerReader.convertToJoules(value: 1_000_000, unit: "µJ") ?? 0) - 1.0) < 1e-6)
        #expect(abs((IOReportPowerReader.convertToJoules(value: 500, unit: "mJ") ?? 0) - 0.5) < 1e-6)
        #expect(abs((IOReportPowerReader.convertToJoules(value: 1_000_000_000, unit: "nJ") ?? 0) - 1.0) < 1e-6)
        #expect(IOReportPowerReader.convertToJoules(value: 10, unit: "unknown") == nil)

        let snap = ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: MacPowerProfile.lookup(modelIdentifier: "Mac14,9"),
            isExternalConnected: false,
            isCharging: false,
            adapter: nil,
            smcSensors: SMCSensorSnapshot(available: true, dcInWatts: 0, systemTotalWatts: 15.0),
            battery: BatteryDeepSnapshot(
                socMacOS: 50, designCapacityMah: 6000, nominalChargeCapacityMah: 6000,
                rawMaxCapacityMah: 6000, rawCurrentCapacityMah: 3000,
                voltageMv: 12000, instantAmperageMa: -1250, batteryPowerMw: -15000, cycleCount: 100
            )
        )
        let report = ChargingIntelligenceAnalyzer().analyze(snapshot: snap)
        let rt = try #require(report.runtimeProfile)
        // 50% of ~69-72 Wh at 15 W => ~138-145 min; light 6W > current > heavy 25W
        #expect(rt.lightLoadMinutes > (rt.currentLoadMinutes ?? 0))
        #expect((rt.currentLoadMinutes ?? 0) > rt.heavyLoadMinutes)
    }

    @Test("Top-Up to 100% auto-restores prior limit on full charge or unplug")
    func topUpAutoRestore() {
        let controller = ChargeLimiterController(defaults: nil)
        controller.isOptInEnabled = true
        controller.mode = .limit(targetPct: 80, sailingDelta: 5)
        controller.startTopUpTo100()
        #expect(controller.mode == .topUpTo100)
        #expect(controller.preTopUpMode == .limit(targetPct: 80, sailingDelta: 5))

        // Still charging at 90% -> remains in topUpTo100
        let at90 = ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: MacPowerProfile.lookup(modelIdentifier: "Mac14,9"),
            isExternalConnected: true,
            isCharging: true,
            adapter: nil,
            battery: BatteryDeepSnapshot(
                socMacOS: 90, designCapacityMah: 6000, nominalChargeCapacityMah: 5800,
                rawMaxCapacityMah: 5800, rawCurrentCapacityMah: 5220, cycleCount: 100
            )
        )
        #expect(controller.checkTopUpAutoRestore(snapshot: at90) == nil)
        #expect(controller.mode == .topUpTo100)

        // Reaches 100% -> restores 80% limit
        let at100 = ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: MacPowerProfile.lookup(modelIdentifier: "Mac14,9"),
            isExternalConnected: true,
            isCharging: false,
            adapter: nil,
            battery: BatteryDeepSnapshot(
                socMacOS: 100, designCapacityMah: 6000, nominalChargeCapacityMah: 5800,
                rawMaxCapacityMah: 5800, rawCurrentCapacityMah: 5800, cycleCount: 100
            )
        )
        let restored = controller.checkTopUpAutoRestore(snapshot: at100)
        #expect(restored == .limit(targetPct: 80, sailingDelta: 5))
        #expect(controller.mode == .limit(targetPct: 80, sailingDelta: 5))
        #expect(controller.preTopUpMode == nil)
    }

    @MainActor
    @Test("Session CSV & Markdown bench report export and BatteryHealthForecast projection")
    func benchReportAndBatteryForecast() throws {
        let t0 = Date()
        let pts = [
            TelemetryPoint(timestamp: t0, inputWatts: 60, systemWatts: 20, batteryWatts: 36, vbusVolts: 20.0, ibusAmps: 3.0, efficiencyPct: 93, socPercent: 50, batteryTempC: 34.5, maxFanRPM: 1500),
            TelemetryPoint(timestamp: t0.addingTimeInterval(60), inputWatts: 58, systemWatts: 22, batteryWatts: 32, vbusVolts: 19.8, ibusAmps: 2.93, efficiencyPct: 93, socPercent: 52, batteryTempC: 36.2, maxFanRPM: 2400)
        ]
        let csv = PowerTelemetryMonitor.formatPointsCSV(pts)
        #expect(csv.contains("MaxFanRPM"))
        #expect(csv.contains("2400"))

        let snap = ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: MacPowerProfile.lookup(modelIdentifier: "Mac14,9"),
            isExternalConnected: true,
            isCharging: true,
            adapter: AdapterSnapshot(watts: 60, currentMa: 3000, voltageMv: 20000, familyCode: 0xE000400A, familyName: "USB-C PD"),
            battery: BatteryDeepSnapshot(
                socMacOS: 52, designCapacityMah: 6000, nominalChargeCapacityMah: 5700,
                rawMaxCapacityMah: 5700, rawCurrentCapacityMah: 2964, cycleCount: 200
            )
        )
        let score = ChargerScorer.evaluate(snapshot: snap)
        let md = PowerTelemetryMonitor.formatBenchReportMarkdown(points: pts, snapshot: snap, score: score)
        #expect(md.contains("VoltScope Bench Session Report"))
        #expect(md.contains("2400 RPM"))
        #expect(md.contains("36.2 °C"))

        // Battery forecast over 30 days & 10 cycles
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("voltscope-forecast-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let store = BatteryHistoryStore(directoryURL: tmpDir)
        let d0 = Date(timeIntervalSince1970: 1_760_000_000)
        let d1 = d0.addingTimeInterval(30 * 86400)
        store.recordDaily(snapshot: ChargerSnapshot(
            timestamp: d0, macModel: "Mac14,9", macProfile: MacPowerProfile.lookup(modelIdentifier: "Mac14,9"),
            isExternalConnected: false, isCharging: false, adapter: nil,
            battery: BatteryDeepSnapshot(socMacOS: 80, designCapacityMah: 6000, nominalChargeCapacityMah: 5520, rawMaxCapacityMah: 5520, rawCurrentCapacityMah: 4416, cycleCount: 200)
        ), avgWeightedRaMOhm: 80)
        store.recordDaily(snapshot: ChargerSnapshot(
            timestamp: d1, macModel: "Mac14,9", macProfile: MacPowerProfile.lookup(modelIdentifier: "Mac14,9"),
            isExternalConnected: false, isCharging: false, adapter: nil,
            battery: BatteryDeepSnapshot(socMacOS: 80, designCapacityMah: 6000, nominalChargeCapacityMah: 5460, rawMaxCapacityMah: 5460, rawCurrentCapacityMah: 4368, cycleCount: 210)
        ), avgWeightedRaMOhm: 82)
        let fc = try #require(store.forecastTo80Percent(currentCycleCount: 210, currentHealthPercent: 91.0, now: d1))
        #expect(fc.cyclesTo80 > 0)
        #expect(fc.wearPercentPer100Cycles > 0)
        #expect(fc.projected80Date != nil)
    }
}
