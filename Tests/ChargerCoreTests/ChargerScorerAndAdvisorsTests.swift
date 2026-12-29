import Foundation
import Testing
@testable import ChargerCore

@Suite("Charger Scorer, Intelligence, Limiter & Advisors Tests")
struct ChargerScorerAndAdvisorsTests {
    private func makeSampleSnapshot(
        watts: Int = 96,
        currentMa: Int = 4690,
        voltageMv: Int = 20000,
        soc: Int = 55,
        systemLoadMw: Int = 18000,
        batteryPowerMw: Int = 62000,
        inputPowerMw: Int = 82000
    ) -> ChargerSnapshot {
        let profile = MacPowerProfile.lookup(modelIdentifier: "Mac14,9")
        let pdos = [
            USBPDDecoder.decodePDO(0x0801912C, position: 1),
            USBPDDecoder.decodePDO(0x000641D5, position: 4),
            USBPDDecoder.decodePDO(0xC0DC213C, position: 5)
        ]
        let rdo = USBPDDecoder.decodeRDO(0x410755D5, pdos: pdos)
        let pc = PortControllerSnapshot(
            portIndex: 0,
            rawPDOs: [0x0801912C, 0, 0, 0x000641D5, 0xC0DC213C],
            decodedPDOs: pdos,
            nPDOs: 5,
            nEprPDOs: 0,
            activeContractRdoRaw: 0x410755D5,
            activeContractRdo: rdo
        )
        let adapter = AdapterSnapshot(
            watts: watts,
            currentMa: currentMa,
            voltageMv: voltageMv,
            adapterID: 0x1234,
            familyCode: 0xE000400C,
            familyName: "MagSafe 3 (USB-PD)",
            name: "96W USB-C Power Adapter",
            manufacturer: "Apple Inc.",
            serialString: "C02TESTSERIAL"
        )
        let telemetry = LivePowerTelemetry(
            systemVoltageInMv: voltageMv,
            systemCurrentInMa: currentMa,
            systemPowerInMw: inputPowerMw,
            systemLoadMw: systemLoadMw,
            batteryPowerMw: batteryPowerMw,
            chargerVbusMv: voltageMv,
            chargerIbusMa: currentMa,
            chargerPowerMw: inputPowerMw,
            chargerEfficiencyPct: 92.0
        )
        let battery = BatteryDeepSnapshot(
            socMacOS: soc,
            socHardware: soc,
            designCapacityMah: 6075,
            nominalChargeCapacityMah: 5400,
            rawMaxCapacityMah: 5350,
            rawCurrentCapacityMah: 2950,
            voltageMv: 11800,
            amperageMa: 5200,
            cycleCount: 120,
            designCycleCount: 1000,
            temperatureC: 31.0,
            banks: [
                BatteryBankSnapshot(bankIndex: 1, cellVoltageMv: 3930, qmaxMah: 5400, weightedRaMOhm: 72),
                BatteryBankSnapshot(bankIndex: 2, cellVoltageMv: 3936, qmaxMah: 5405, weightedRaMOhm: 74),
                BatteryBankSnapshot(bankIndex: 3, cellVoltageMv: 3932, qmaxMah: 5398, weightedRaMOhm: 71)
            ]
        )
        return ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: profile,
            isExternalConnected: true,
            isCharging: batteryPowerMw > 0,
            adapter: adapter,
            portControllers: [pc],
            telemetry: telemetry,
            battery: battery
        )
    }

    @Test("5-Axis ChargerScorer grades 96W Apple charger as A/B and detects 3A bottleneck")
    func scorerAndBottleneck() {
        let strong = makeSampleSnapshot()
        let report = ChargerScorer.evaluate(snapshot: strong)
        #expect(report.totalScore >= 80)
        #expect(report.grade == .a || report.grade == .b)
        #expect(report.axes.count == 5)

        let intel = ChargingIntelligenceAnalyzer().analyze(snapshot: strong)
        #expect(intel.phase == .fastCC)
        #expect(intel.eta.minutesTo80 != nil)
        #expect(intel.eta.isDrainingWhilePlugged == false)

        // Draining while plugged in scenario
        let draining = makeSampleSnapshot(watts: 30, currentMa: 1500, systemLoadMw: 45000, batteryPowerMw: -15000, inputPowerMw: 30000)
        let drainIntel = ChargingIntelligenceAnalyzer().analyze(snapshot: draining)
        #expect(drainIntel.bottleneck.severity == "critical")
        #expect(drainIntel.eta.isDrainingWhilePlugged == true)

        // Plug-in settling scenario: AppleSmartBattery still has stale on-battery sample (SystemPowerIn=0, BatteryPower=-41.7W)
        // while AppleSMC already reports live DC-In (55.6W) and PSTR (45.3W).
        let settling = ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: strong.macProfile,
            isExternalConnected: true,
            isCharging: false,
            adapter: AdapterSnapshot(watts: 60, currentMa: 3000, voltageMv: 20000, familyCode: 0xE000400A, familyName: "USB-C PD"),
            telemetry: LivePowerTelemetry(systemPowerInMw: 0, systemLoadMw: 41686, batteryPowerMw: -41686),
            smcSensors: SMCSensorSnapshot(available: true, dcInWatts: 55.6, systemTotalWatts: 45.3, dcInVolts: 18.66, dcInAmps: 2.98),
            battery: strong.battery
        )
        #expect(settling.isPowerTelemetrySettling == true)
        #expect(abs(settling.liveBatteryWatts - 10.3) < 0.2)
        let settlingIntel = ChargingIntelligenceAnalyzer().analyze(snapshot: settling)
        #expect(settlingIntel.bottleneck.limitingFactor == "Settling")
        #expect(settlingIntel.bottleneck.severity == "info")

        // Unplug settling scenario: unplugged, AppleSmartBattery still stale at 0 mA while AppleSMC PSTR is 14.7 W.
        let unplugSettling = ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: strong.macProfile,
            isExternalConnected: false,
            isCharging: false,
            adapter: nil,
            telemetry: LivePowerTelemetry(systemPowerInMw: 0, systemLoadMw: 0, batteryPowerMw: 0),
            smcSensors: SMCSensorSnapshot(available: true, dcInWatts: 0, systemTotalWatts: 14.7),
            battery: BatteryDeepSnapshot(
                socMacOS: 100, designCapacityMah: 6000, nominalChargeCapacityMah: 5700,
                rawMaxCapacityMah: 5700, rawCurrentCapacityMah: 5700,
                voltageMv: 12600, instantAmperageMa: 0, batteryPowerMw: 0, cycleCount: 120
            )
        )
        #expect(abs(unplugSettling.liveBatteryWatts - (-14.7)) < 0.05)

        // Once the gas gauge reports real discharge (-15.4 W), prefer the gas gauge over PSTR (-14.7 W).
        let unplugSettled = ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: strong.macProfile,
            isExternalConnected: false,
            isCharging: false,
            adapter: nil,
            telemetry: LivePowerTelemetry(systemPowerInMw: 0, systemLoadMw: 14700, batteryPowerMw: -15400),
            smcSensors: SMCSensorSnapshot(available: true, dcInWatts: 0, systemTotalWatts: 14.7),
            battery: BatteryDeepSnapshot(
                socMacOS: 99, designCapacityMah: 6000, nominalChargeCapacityMah: 5700,
                rawMaxCapacityMah: 5700, rawCurrentCapacityMah: 5643,
                voltageMv: 12000, instantAmperageMa: -1283, batteryPowerMw: -15400, cycleCount: 120
            )
        )
        #expect(abs(unplugSettled.liveBatteryWatts - (-15.396)) < 0.05)

        // While plugged in with an idle full battery (0 mA), keep 0 W even if PSTR briefly exceeds PDTR.
        let pluggedSpike = ChargerSnapshot(
            macModel: "Mac14,9",
            macProfile: strong.macProfile,
            isExternalConnected: true,
            isCharging: false,
            adapter: AdapterSnapshot(watts: 60, currentMa: 3000, voltageMv: 20000, familyCode: 0xE000400A, familyName: "USB-C PD"),
            telemetry: LivePowerTelemetry(systemPowerInMw: 20000, systemLoadMw: 27000, batteryPowerMw: 0),
            smcSensors: SMCSensorSnapshot(available: true, dcInWatts: 20.0, systemTotalWatts: 27.0),
            battery: BatteryDeepSnapshot(
                socMacOS: 100, designCapacityMah: 6000, nominalChargeCapacityMah: 5700,
                rawMaxCapacityMah: 5700, rawCurrentCapacityMah: 5700,
                voltageMv: 12600, instantAmperageMa: 0, batteryPowerMw: 0, cycleCount: 120
            )
        )
        #expect(abs(pluggedSpike.liveBatteryWatts) < 0.01)
    }

    @Test("ChargeLimiterController Sailing Mode hysteresis transitions")
    func chargeLimiterHysteresis() {
        let mode = ChargeLimiterMode.limit(targetPct: 80, sailingDelta: 5)

        // Charging below 80%: no inhibit
        let e1 = ChargeLimiterController.evaluateTransition(
            mode: mode, currentSoc: 78, isExternalConnected: true,
            currentlyInhibiting: false, currentlyForceDischarging: false
        )
        #expect(e1.action == .none)
        #expect(e1.nextInhibitingState == false)

        // Hits 80%: enable inhibit
        let e2 = ChargeLimiterController.evaluateTransition(
            mode: mode, currentSoc: 80, isExternalConnected: true,
            currentlyInhibiting: false, currentlyForceDischarging: false
        )
        #expect(e2.action == .enableChargeInhibit)
        #expect(e2.nextInhibitingState == true)

        // Drops to 77% while inhibiting (above 75% sailing floor): stay inhibited
        let e3 = ChargeLimiterController.evaluateTransition(
            mode: mode, currentSoc: 77, isExternalConnected: true,
            currentlyInhibiting: true, currentlyForceDischarging: false
        )
        #expect(e3.action == .none)
        #expect(e3.nextInhibitingState == true)

        // Drops to 75% sailing floor: resume charging
        let e4 = ChargeLimiterController.evaluateTransition(
            mode: mode, currentSoc: 75, isExternalConnected: true,
            currentlyInhibiting: true, currentlyForceDischarging: false
        )
        #expect(e4.action == .disableChargeInhibit)
        #expect(e4.nextInhibitingState == false)
    }

    @Test("LoadStressAnalyzer calculates voltage droop and OLS effective resistance")
    func stressTestMath() {
        let samples = [
            StressTestSample(elapsedSec: 1, vbusV: 20.00, ibusA: 0.50, watts: 10.0),
            StressTestSample(elapsedSec: 15, vbusV: 19.60, ibusA: 4.50, watts: 88.2),
            StressTestSample(elapsedSec: 30, vbusV: 19.65, ibusA: 4.20, watts: 82.5)
        ]
        let verdict = LoadStressAnalyzer.evaluate(samples: samples, nominalVoltageV: 20.0)
        #expect(verdict.passed == true)
        #expect(abs(verdict.voltageDroopPercent - 2.0) < 0.05)
        // OLS slope across the 3 points yields ~97.7 mOhm with high R²
        #expect(abs(verdict.effectiveResistanceMOhm - 97.7) < 2.0)
        #expect(verdict.confidence == "High")
        #expect((verdict.rSquared ?? 0) > 0.95)
        #expect(verdict.hasCableDropCompensation == false)
    }

    @Test("Session-delta fault scoring & FedDetail port-index matching")
    func sessionBaselineFaultDeltasAndFedPortMatch() {
        let profile = MacPowerProfile.lookup(modelIdentifier: "Mac14,9")
        let pdos = [
            USBPDDecoder.decodePDO(0x0801912C, position: 1),
            USBPDDecoder.decodePDO(0x000641D5, position: 4),
            USBPDDecoder.decodePDO(0xC0DC213C, position: 5)
        ]
        let rdo = USBPDDecoder.decodeRDO(0x410755D5, pdos: pdos)
        let port = PortHardwareSnapshot(
            id: "Port-USB-C@2", name: "Port-USB-C@2", portType: "USB-C",
            active: true, hasActivePowerIn: true, overcurrentCount: 2
        )
        let pc = PortControllerSnapshot(
            portIndex: 1,
            rawPDOs: [0x0801912C, 0, 0, 0x000641D5, 0xC0DC213C],
            decodedPDOs: pdos, nPDOs: 5, nEprPDOs: 0,
            activeContractRdoRaw: 0x410755D5, activeContractRdo: rdo,
            capMismatch: 2, hardResetCount: 3, fetStatus: 12, pdState: 5
        )
        // Port 0 has stale PD 2.0 dock; Port 1 (active) has PD 3.0 Anker VID 0x291A
        let feds = [
            FedDetailSnapshot(portIndex: 0, pdSpecRevision: 1, dualRolePower: true, vendorID: 0x2109, productID: 0x0001, portPowerRole: 0, pwrPolicySt: 0, externalConnected: false),
            FedDetailSnapshot(portIndex: 1, pdSpecRevision: 2, dualRolePower: false, vendorID: 0x291A, productID: 0x1234, portPowerRole: 0, pwrPolicySt: 0, externalConnected: true)
        ]
        let adapter = AdapterSnapshot(
            watts: 96, currentMa: 4690, voltageMv: 20000,
            adapterID: 1, familyCode: 0xE000400A, familyName: "USB-C PD",
            name: "Anker 100W", manufacturer: "Anker"
        )
        let snap = ChargerSnapshot(
            macModel: "Mac14,9", macProfile: profile, isExternalConnected: true, isCharging: true,
            adapter: adapter, ports: [port], portControllers: [pc], fedDetails: feds
        )

        // Baseline captured on attach has 5 prior faults + 2 prior overcurrents -> 0 new faults -> Axis 3 = 15/15
        let baseline = SessionBaselineCounters.capture(from: snap)
        let cleanReport = ChargerScorer.evaluate(snapshot: snap, sessionBaseline: baseline)
        let axis3Clean = cleanReport.axes.first { $0.name == "Protocol Integrity" }
        let axis5 = cleanReport.axes.first { $0.name == "Identity & Transparency" }
        #expect(axis3Clean?.score == 15)
        #expect(axis3Clean?.notes.first?.contains("not penalized") == true)
        #expect(axis5?.notes.contains { $0.contains("0x291A") && $0.contains("Anker") } == true)

        // New fault mid-session (hardResetCount 3 -> 4) -> deducts 3 pts
        let pcAfterFault = PortControllerSnapshot(
            portIndex: 1,
            rawPDOs: pc.rawPDOs, decodedPDOs: pdos, nPDOs: 5, nEprPDOs: 0,
            activeContractRdoRaw: 0x410755D5, activeContractRdo: rdo,
            capMismatch: 2, hardResetCount: 4, fetStatus: 12, pdState: 5
        )
        let faultedSnap = ChargerSnapshot(
            macModel: "Mac14,9", macProfile: profile, isExternalConnected: true, isCharging: true,
            adapter: adapter, ports: [port], portControllers: [pcAfterFault], fedDetails: feds
        )
        let faultedReport = ChargerScorer.evaluate(snapshot: faultedSnap, sessionBaseline: baseline)
        let axis3Faulted = faultedReport.axes.first { $0.name == "Protocol Integrity" }
        #expect(axis3Faulted?.score == 12)
    }

    @Test("LiveStabilityTracker handles 5V -> 20V -> 28V voltage steps without false deviation")
    func stabilityTrackerVoltageSteps() {
        let profile = MacPowerProfile.lookup(modelIdentifier: "Mac14,10")
        let pdo5 = USBPDDecoder.decodePDO(0x0801912C, position: 1) // 5V 3A
        let pdo20 = USBPDDecoder.decodePDO(0x000641F4, position: 4) // 20V 5A
        let pdo28 = USBPDDecoder.decodePDO((28 * 20 << 10) | 500, position: 8) // 28V 5A
        let pdos = [pdo5, pdo20, pdo28]

        let rdo5 = USBPDDecoder.decodeRDO((1 << 28) | (300 << 10) | 300, pdos: pdos)
        let rdo20 = USBPDDecoder.decodeRDO((4 << 28) | (500 << 10) | 500, pdos: pdos)
        let rdo28 = USBPDDecoder.decodeRDO((8 << 28) | (500 << 10) | 500, pdos: pdos)

        func makeStepSnap(rdo: DecodedRDO, vbus: Double, ibus: Double) -> ChargerSnapshot {
            let pc = PortControllerSnapshot(
                portIndex: 0, rawPDOs: pdos.map(\.raw), decodedPDOs: pdos, nPDOs: 3, nEprPDOs: 1,
                activeContractRdoRaw: rdo.raw, activeContractRdo: rdo, fetStatus: 12, pdState: 5
            )
            return ChargerSnapshot(
                macModel: "Mac14,10", macProfile: profile, isExternalConnected: true, isCharging: true,
                adapter: AdapterSnapshot(watts: 140, currentMa: 5000, voltageMv: Int((rdo.operatingVoltageV ?? 20) * 1000)),
                portControllers: [pc],
                smcSensors: SMCSensorSnapshot(available: true, dcInWatts: vbus * ibus, systemTotalWatts: 20, dcInVolts: vbus, dcInAmps: ibus)
            )
        }

        let tracker = LiveStabilityTracker()
        tracker.record(snapshot: makeStepSnap(rdo: rdo5, vbus: 5.02, ibus: 0.5))
        // Transition to 20V (transition poll has stale 5.05V, then settled 19.95V)
        tracker.record(snapshot: makeStepSnap(rdo: rdo20, vbus: 5.05, ibus: 1.0))
        tracker.record(snapshot: makeStepSnap(rdo: rdo20, vbus: 19.95, ibus: 3.0))
        // Transition to 28V EPR
        tracker.record(snapshot: makeStepSnap(rdo: rdo28, vbus: 20.0, ibus: 3.0))
        tracker.record(snapshot: makeStepSnap(rdo: rdo28, vbus: 27.90, ibus: 4.5))
        tracker.record(snapshot: makeStepSnap(rdo: rdo28, vbus: 27.85, ibus: 4.6))

        let st = tracker.stats()
        #expect(st.renegotiationCount == 2)
        #expect((st.maxDeviationPct ?? 99) < 1.0)
        #expect((st.minVbusV ?? 0) > 27.5)
        #expect((st.maxVbusV ?? 0) < 28.2)
    }

    @Test("OLS stress analyzer detects cable-drop compensation, low-deltaI confidence, and legacy JSON decode")
    func stressAnalyzerCompensationAndLegacyDecode() throws {
        // Cable-drop compensation: VBUS rises slightly from 20.00V -> 20.22V under load
        let compSamples = [
            StressTestSample(elapsedSec: 1, vbusV: 20.00, ibusA: 0.50, watts: 10.0),
            StressTestSample(elapsedSec: 10, vbusV: 20.10, ibusA: 2.50, watts: 50.25),
            StressTestSample(elapsedSec: 20, vbusV: 20.18, ibusA: 4.00, watts: 80.72),
            StressTestSample(elapsedSec: 30, vbusV: 20.22, ibusA: 4.50, watts: 91.0)
        ]
        let comp = LoadStressAnalyzer.evaluate(samples: compSamples, nominalVoltageV: 20.0)
        #expect(comp.passed == true)
        #expect(comp.hasCableDropCompensation == true)
        #expect(comp.effectiveResistanceMOhm == 0)

        // Small deltaI at high SoC -> Low confidence + coachingTip
        let lowDeltaSamples = [
            StressTestSample(elapsedSec: 1, vbusV: 20.00, ibusA: 0.40, watts: 8.0),
            StressTestSample(elapsedSec: 15, vbusV: 19.98, ibusA: 0.55, watts: 11.0),
            StressTestSample(elapsedSec: 30, vbusV: 19.97, ibusA: 0.60, watts: 12.0)
        ]
        let lowConf = LoadStressAnalyzer.evaluate(samples: lowDeltaSamples, nominalVoltageV: 20.0)
        #expect(lowConf.confidence == "Low")
        #expect(lowConf.coachingTip != nil)

        // Legacy StressTestVerdict JSON (without rSquared/hasCableDropCompensation/confidence/coachingTip)
        let legacyJSON = """
        {
            "timestamp": 0,
            "durationSeconds": 30,
            "idleVbusV": 20.0,
            "minLoadedVbusV": 19.7,
            "peakWatts": 85.0,
            "voltageDroopPercent": 1.5,
            "effectiveResistanceMOhm": 95.0,
            "passed": true,
            "summary": "Clean regulation"
        }
        """
        let decoded = try JSONDecoder().decode(StressTestVerdict.self, from: Data(legacyJSON.utf8))
        #expect(decoded.passed == true)
        #expect(decoded.hasCableDropCompensation == false)
        #expect(decoded.confidence == "Medium")
    }

    @Test("Spec-Honesty distinguishes Mac ceiling & 3A cable cap, and Cable A/B guards mismatched current")
    func specHonestyAndCableABLoadGuard() {
        let mbp14 = MacPowerProfile.lookup(modelIdentifier: "Mac14,9") // 96W target
        let pdo140 = USBPDDecoder.decodePDO((28 * 20 << 10) | 500, position: 8) // 28V 5A = 140W
        let pdo96 = USBPDDecoder.decodePDO(0x000641D5, position: 4) // 20V 4.69A
        let rdo96 = USBPDDecoder.decodeRDO(0x410755D5, pdos: [pdo96, pdo140])
        let pc140 = PortControllerSnapshot(
            portIndex: 0, rawPDOs: [pdo96.raw, pdo140.raw], decodedPDOs: [pdo96, pdo140],
            nPDOs: 2, nEprPDOs: 1, activeContractRdoRaw: rdo96.raw, activeContractRdo: rdo96
        )
        let snap140On14 = ChargerSnapshot(
            macModel: "Mac14,9", macProfile: mbp14, isExternalConnected: true, isCharging: true,
            adapter: AdapterSnapshot(watts: 96, currentMa: 4800, voltageMv: 20000, familyCode: 0xE000400C, familyName: "MagSafe 3"),
            portControllers: [pc140]
        )
        let advice140 = CablePortAdvisor.analyze(snapshot: snap140On14)
        #expect(advice140.specHonestyStatus.hasPrefix("Matches spec"))

        // 100W charger on 3A cable -> Cable-capped (not Mismatch)
        let pdo100 = USBPDDecoder.decodePDO(0x000641F4, position: 4) // 20V 5A = 100W
        let rdo60 = USBPDDecoder.decodeRDO((4 << 28) | (300 << 10) | 300, pdos: [pdo100])
        let pc60 = PortControllerSnapshot(
            portIndex: 0, rawPDOs: [pdo100.raw], decodedPDOs: [pdo100],
            nPDOs: 1, nEprPDOs: 0, activeContractRdoRaw: rdo60.raw, activeContractRdo: rdo60
        )
        let snap3A = ChargerSnapshot(
            macModel: "Mac14,9", macProfile: mbp14, isExternalConnected: true, isCharging: true,
            adapter: AdapterSnapshot(watts: 60, currentMa: 3000, voltageMv: 20000, familyCode: 0xE000400A, familyName: "USB-C PD"),
            portControllers: [pc60]
        )
        let advice3A = CablePortAdvisor.analyze(snapshot: snap3A)
        #expect(advice3A.specHonestyStatus.hasPrefix("Cable-capped"))

        // Cable A/B with mismatched load currents (1.0A vs 4.2A) -> Inconclusive
        let a = CableCaptureSample(label: "Cable A", capturedAt: Date(), negotiatedWatts: 96, vbusV: 20.02, ibusA: 1.0, orientation: "CC1", maxPdoCurrentA: 5.0, faultCount: 0)
        let b = CableCaptureSample(label: "Cable B", capturedAt: Date(), negotiatedWatts: 96, vbusV: 19.65, ibusA: 4.2, orientation: "CC1", maxPdoCurrentA: 5.0, faultCount: 0)
        let cmpInconclusive = CableABComparison.compare(a: a, b: b)
        #expect(cmpInconclusive.isLoadComparable == false)
        #expect(cmpInconclusive.winnerLabel == "Inconclusive")

        // Comparable current (3.0A vs 3.1A) -> Cable A wins on VBUS
        let bSameLoad = CableCaptureSample(label: "Cable B", capturedAt: Date(), negotiatedWatts: 96, vbusV: 19.60, ibusA: 3.1, orientation: "CC1", maxPdoCurrentA: 5.0, faultCount: 0)
        let aSameLoad = CableCaptureSample(label: "Cable A", capturedAt: Date(), negotiatedWatts: 96, vbusV: 19.90, ibusA: 3.0, orientation: "CC1", maxPdoCurrentA: 5.0, faultCount: 0)
        let cmpValid = CableABComparison.compare(a: aSameLoad, b: bSameLoad)
        #expect(cmpValid.isLoadComparable == true)
        #expect(cmpValid.winnerLabel == "Cable A")
    }

    @Test("ChargingIntelligenceAnalyzer distinguishes stale vs actively incrementing thermal throttling and verification statuses")
    func staleVsActiveThermalAndVerificationStatus() {
        let base = makeSampleSnapshot()
        let analyzer = ChargingIntelligenceAnalyzer()

        let staleThermal1 = ChargerSnapshot(
            timestamp: Date(), macModel: base.macModel, macProfile: base.macProfile,
            isExternalConnected: true, isCharging: true, adapter: base.adapter,
            portControllers: base.portControllers, telemetry: base.telemetry,
            chargerHealth: ChargerHardwareHealth(timeChargingThermallyLimitedSec: 120),
            battery: base.battery, thermalPressure: .nominal
        )
        let staleThermal2 = ChargerSnapshot(
            timestamp: Date().addingTimeInterval(2), macModel: base.macModel, macProfile: base.macProfile,
            isExternalConnected: true, isCharging: true, adapter: base.adapter,
            portControllers: base.portControllers, telemetry: base.telemetry,
            chargerHealth: ChargerHardwareHealth(timeChargingThermallyLimitedSec: 120),
            battery: base.battery, thermalPressure: .nominal
        )
        _ = analyzer.analyze(snapshot: staleThermal1)
        let repStale = analyzer.analyze(snapshot: staleThermal2)
        #expect(repStale.bottleneck.limitingFactor != "Thermal Limit")
        #expect(repStale.hadPriorThermalLimiting == true)

        let activeThermal = ChargerSnapshot(
            timestamp: Date().addingTimeInterval(4), macModel: base.macModel, macProfile: base.macProfile,
            isExternalConnected: true, isCharging: true, adapter: base.adapter,
            portControllers: base.portControllers, telemetry: base.telemetry,
            chargerHealth: ChargerHardwareHealth(timeChargingThermallyLimitedSec: 124),
            battery: base.battery, thermalPressure: .nominal
        )
        let repActive = analyzer.analyze(snapshot: activeThermal)
        #expect(repActive.bottleneck.limitingFactor == "Thermal Limit")

        // Verification status progression: Preliminary (idle) -> Load-Observed -> Stress-Verified
        let idleSnap = makeSampleSnapshot(currentMa: 400, systemLoadMw: 8000, batteryPowerMw: 0, inputPowerMw: 8000)
        #expect(ChargerScorer.evaluate(snapshot: idleSnap).verificationStatus == .preliminary)
        #expect(ChargerScorer.evaluate(snapshot: base).verificationStatus == .loadObserved)
        let sv = StressTestVerdict(durationSeconds: 30, idleVbusV: 20, minLoadedVbusV: 19.7, peakWatts: 85, voltageDroopPercent: 1.5, effectiveResistanceMOhm: 90, passed: true, summary: "OK")
        #expect(ChargerScorer.evaluate(snapshot: idleSnap, stressVerdict: sv).verificationStatus == .stressVerified)
    }

    @Test("Bench tools: USB Accessory Power Meter, Multi-Port Splitter, Port Sweep, Charging Curve & Custom Devices")
    func benchToolsAndCustomDevices() {
        // 1. USB Accessory Power Meter (ΔW) — e.g. 5W USB desk light
        let reading = AccessoryPowerMeterAnalyzer.evaluate(
            baselineSamplesW: [12.0, 12.1, 11.9, 12.0, 12.0],
            loadedSamplesW: [17.0, 17.1, 16.9, 17.0, 17.0],
            fullPackWh: 70.0,
            electricityRatePerKWh: 0.20
        )
        #expect(abs(reading.deltaWatts - 5.0) < 0.05)
        #expect(abs(reading.estimatedCurrentMaAt5V - 1000.0) < 10.0)
        #expect(reading.confidence == "High")

        // Noisy baseline -> Low confidence
        let noisy = AccessoryPowerMeterAnalyzer.evaluate(
            baselineSamplesW: [10.0, 18.0, 12.0, 22.0],
            loadedSamplesW: [18.0, 19.0, 18.5, 19.0],
            fullPackWh: 70.0
        )
        #expect(noisy.confidence == "Low")

        // 2. Multi-Port Splitter Test: 100W -> 1.5s blackout -> 65W split
        let t0 = Date()
        let splitSamples = [
            SplitterSample(timestamp: t0, isExternalConnected: true, negotiatedWatts: 100, liveInputWatts: 75, vbusV: 20.0),
            SplitterSample(timestamp: t0.addingTimeInterval(1.0), isExternalConnected: false, negotiatedWatts: 0, liveInputWatts: 0, vbusV: 0),
            SplitterSample(timestamp: t0.addingTimeInterval(2.5), isExternalConnected: true, negotiatedWatts: 65, liveInputWatts: 55, vbusV: 19.9)
        ]
        let splitVerdict = MultiPortSplitterAnalyzer.evaluate(baselineWatts: 100, samples: splitSamples)
        #expect(splitVerdict.hadPowerBlackout == true)
        #expect(abs(splitVerdict.blackoutDurationSec - 1.5) < 0.1)
        #expect(abs(splitVerdict.wattageDroppedBy - 35.0) < 0.1)
        #expect(splitVerdict.passed == false)

        // 3. Port-by-Port Sweep detects outlier port capped at 60W vs 96W
        let sweep = PortSweepAnalyzer.evaluate(entries: [
            PortSweepEntry(portID: "p1", portName: "USB-C@1", negotiatedWatts: 96, vbusV: 19.8, ibusA: 4.5, orientation: "CC1", faultCount: 0, usb3LinkFailures: 0, overcurrentCount: 0),
            PortSweepEntry(portID: "p2", portName: "USB-C@2", negotiatedWatts: 60, vbusV: 19.9, ibusA: 3.0, orientation: "CC1", faultCount: 0, usb3LinkFailures: 0, overcurrentCount: 0)
        ])
        #expect(sweep.isConsistent == false)
        #expect(sweep.outlierPorts.contains("USB-C@2"))

        // 4. Charging Curve Recorder detects CC -> CV taper knee at 80%
        let curve = [
            ChargingCurvePoint(timestamp: t0, socPercent: 40, inputWatts: 90, batteryWatts: 70, batteryTempC: 33, phase: .fastCC),
            ChargingCurvePoint(timestamp: t0.addingTimeInterval(600), socPercent: 70, inputWatts: 85, batteryWatts: 65, batteryTempC: 36, phase: .fastCC),
            ChargingCurvePoint(timestamp: t0.addingTimeInterval(1200), socPercent: 80, inputWatts: 60, batteryWatts: 40, batteryTempC: 35, phase: .taperCV)
        ]
        let curveSummary = ChargingCurveAnalyzer.summarize(points: curve)
        #expect(curveSummary?.detectedCVKneeSoc == 80)
        #expect(ChargingCurveAnalyzer.exportCSV(points: curve).contains("SoCPct,InputW,BatteryW"))

        // 5. Custom Device in DeviceCompatibilityMatrix
        let custom = [CustomDeviceSpec(name: "My Desk Light", category: "Accessory", requiredVoltageV: 5, requiredWatts: 10, requiresPPS: false)]
        let pdo5 = USBPDDecoder.decodePDO(0x0801912C, position: 1) // 5V 3A = 15W
        let matrix = DeviceCompatibilityMatrix.evaluate(pdos: [pdo5], negotiatedWatts: 15, customDevices: custom)
        #expect(matrix.first?.deviceName == "My Desk Light ★")
        #expect(matrix.first?.verdict == "Fast Charge")
    }

    @Test("Device Compatibility Matrix, BatteryHealthAnalyzer & SessionEventTracker")
    func advisorsAndEvents() {
        let snap = makeSampleSnapshot()
        let matrix = DeviceCompatibilityMatrix.evaluate(pdos: snap.activePortController?.decodedPDOs ?? [], negotiatedWatts: 96)
        #expect(matrix.count >= 6)
        #expect(matrix.first(where: { $0.deviceName.contains("14\"") })?.verdict == "Fast Charge")

        let health = BatteryHealthAnalyzer.analyze(snapshot: snap)
        #expect(health.cellImbalanceMv == 6)
        #expect(health.conditionLabel == "Healthy")

        let tracker = SessionEventTracker()
        tracker.ingest(snap)
        let unplugged = ChargerSnapshot(macModel: "Mac14,9", macProfile: snap.macProfile, isExternalConnected: false, isCharging: false, adapter: nil)
        let emitted = tracker.ingest(unplugged)
        #expect(emitted.contains { $0.category == .connection })
    }
}
