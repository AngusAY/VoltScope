import ChargerCore
import Foundation

func printUsage() {
    print("""
    voltscope-cli — Read-Only macOS Charger, USB-PD & Battery Inspector

    Usage:
      voltscope-cli --summary [--redact | --no-redact]
      voltscope-cli --json [--redact | --no-redact]
      voltscope-cli --pdos
      voltscope-cli --battery
      voltscope-cli --cables
      voltscope-cli --processes
      voltscope-cli --markdown [--redact | --no-redact]
    """)
}

let args = Set(CommandLine.arguments.dropFirst())
if args.contains("--help") || args.contains("-h") {
    printUsage()
    exit(0)
}

let redact = !args.contains("--no-redact")
let reader = IOKitPowerReader()
let snapshot = reader.readSnapshot()
let score = ChargerScorer.evaluate(snapshot: snapshot)
let intel = ChargingIntelligenceAnalyzer().analyze(snapshot: snapshot)
let batHealth = BatteryHealthAnalyzer.analyze(snapshot: snapshot)

if args.contains("--json") {
    print(DiagnosticReportExporter.exportJSON(snapshot: snapshot, redactSerialNumbers: redact))
} else if args.contains("--markdown") {
    print(DiagnosticReportExporter.exportMarkdown(snapshot: snapshot, score: score, intelligence: intel, redactSerialNumbers: redact))
} else if args.contains("--pdos") {
    print("USB-PD Port Controllers (\(snapshot.portControllers.count) ports):")
    for pc in snapshot.portControllers {
        let isLive = snapshot.isPortControllerLive(pc.portIndex)
        let liveTag = isLive ? " [LIVE]" : ""
        let rdoStr = pc.activeContractRdo.map { "RDO \($0.rawHex) (Pos #\($0.objectPosition))" } ?? "No active RDO"
        let count = pc.decodedPDOs.count
        print("  Port #\(pc.portIndex + 1)\(liveTag): \(count) \(count == 1 ? "PDO" : "PDOs") | \(rdoStr) | FET=0x\(String(pc.fetStatus, radix: 16, uppercase: true)) PDst=\(pc.pdState) | Faults: \(pc.totalFaultCount)")
        for pdo in pc.decodedPDOs {
            let activeMark = (pc.activeContractRdo?.objectPosition == pdo.position) ? "*" : " "
            print("   \(activeMark) #\(pdo.position) [\(pdo.rawHex)] \(pdo.summary)")
        }
    }
} else if args.contains("--cables") {
    let markers = CableAndUSBReader.readAllCableEMarkers()
    let devices = CableAndUSBReader.readConnectedUSBAndThunderboltDevices()
    print("Physical Ports (\(snapshot.ports.count)):")
    for p in snapshot.ports {
        let powerTag = p.hasActivePowerIn ? " [POWER IN]" : ""
        print("  \(p.name) [\(p.portType)]\(powerTag) | \(p.active ? "Active" : "Idle") | Orient: \(p.plugOrientation ?? "—") | Transports: \(p.transportsActive.joined(separator: ","))")
    }
    print("Cable SOP / eMarker Info (\(markers.count)):")
    for m in markers {
        print("  \(m.portName): eMarker=\(m.hasEMarker ? "Yes" : "No") | \(m.maxWatts)W (\(m.maxVoltageV)V/\(m.maxCurrentA)A) | Speed: \(m.ratedSpeedLabel)")
    }
    print("Connected USB / Thunderbolt Devices (\(devices.count)):")
    for d in devices {
        print("  \(d.name) [\(d.portLabel)] — \(d.speedLabel)" + (d.busCurrentMa.map { " · \($0) mA" } ?? ""))
    }
} else if args.contains("--processes") {
    let procs = ProcessAndSystemPowerReader.readTopProcesses(
        systemWatts: snapshot.liveSystemLoadWatts,
        assertions: snapshot.powerAssertions,
        limit: 10
    )
    print(String(format: "Top Power Processes (System Load: %.1f W):", snapshot.liveSystemLoadWatts))
    for p in procs {
        let wake = p.hasSleepAssertion ? " [PreventSleep]" : ""
        print(String(format: "  PID %-6d  %5.1f%% CPU  %4.1f%% MEM  ~%4.1f W  %@%@",
                     p.pid, p.cpuPercent, p.memPercent, p.estimatedWatts, p.name as NSString, wake as NSString))
    }
} else if args.contains("--battery") {
    let b = snapshot.battery
    print("Battery Deep Health — \(snapshot.macProfile.displayName) (\(snapshot.macModel))")
    print(String(format: "  SoC: %d%% (HW: %@) | Health: %.1f%% (%@) | Cycles: %d",
                 b.socMacOS, b.socHardware.map { "\($0)%" } ?? "N/A", b.healthPercent, batHealth.conditionLabel, b.cycleCount))
    print("  Capacity: \(b.rawCurrentCapacityMah) / \(b.rawMaxCapacityMah) mAh (Design: \(b.designCapacityMah) mAh)")
    print("  Vendor: \(b.cellVendor ?? "Not reported") | Gas Gauge: \(b.deviceName ?? "Not reported")")
    print("  Cell Imbalance: \(batHealth.imbalanceStatus)")
    for bank in b.banks {
        print("    Bank \(bank.bankIndex): \(bank.cellVoltageMv.map { "\($0) mV" } ?? "—") | Qmax: \(bank.qmaxMah.map { "\($0) mAh" } ?? "—") | WeightedRa: \(bank.weightedRaMOhm.map { "\($0) mΩ" } ?? "—")")
    }
    if snapshot.smcSensors.available {
        let temps = snapshot.smcSensors.batteryTempsC.map { String(format: "%.1f°C", $0) }.joined(separator: " / ")
        print("  SMC Battery Temps (TB0T–TB2T): \(temps.isEmpty ? "N/A" : temps)")
    }
} else {
    // Default: --summary
    let snap = redact ? DiagnosticReportExporter.redact(snapshot) : snapshot
    print("VoltScope Summary — \(snap.macProfile.displayName) (\(snap.macModel))")
    if let ad = snap.adapter {
        let portLabel = snap.activePowerPort.map { " via \($0.name.replacingOccurrences(of: "Port-", with: ""))" } ?? ""
        print("  Charger:    \(ad.displayTitle) (\(ad.watts) W, \(ad.familyName))\(portLabel)")
        let meta = [
            ad.manufacturer.map { "Make: \($0)" },
            ad.model.map { "Model: \($0)" },
            ad.fwVersion.map { "FW: \($0)" },
            ad.hwVersion.map { "HW: \($0)" },
            ad.adapterPowerTier.map { "Tier: \($0)" },
            ad.pmuConfigurationMa.map { "PMU: \($0) mA" }
        ].compactMap { $0 }
        if !meta.isEmpty {
            print("  Details:    \(meta.joined(separator: " | "))")
        }
        print("  Score:      \(score.totalScore)/100 (Grade \(score.grade.rawValue) · \(score.verificationStatus.rawValue)) — \(score.headline)")
        print("  Scope:      \(score.scopeDisclaimer)")
    } else {
        print("  Charger:    Disconnected (On Battery)")
    }
    let vbusStr = snap.liveVbusVolts.map { String(format: "%.2f V", $0) } ?? "—"
    let ibusStr = snap.liveIbusAmps.map { String(format: "%.2f A", $0) } ?? "—"
    let effStr: String = {
        guard snap.isExternalConnected, let eff = snap.telemetry.chargerEfficiencyPct, eff > 0 else { return "" }
        return String(format: " | Stage Eff %.0f%%", eff)
    }()
    print(String(format: "  Power Flow: Input %.1f W (%@ · %@) | System %.1f W | Battery %+.1f W%@",
                 snap.liveInputWatts, vbusStr, ibusStr, snap.liveSystemLoadWatts, snap.liveBatteryWatts, effStr))
    let hwFlags = USBPDDecoder.decodeChargingReasonDetails(
        slowReason: snap.chargerHealth.slowChargingReason,
        inhibitReason: snap.chargerHealth.chargerInhibitReason,
        notChargingReason: snap.chargerHealth.notChargingReason,
        ilimBackoff: snap.chargerHealth.hwIlimBackoffReason
    )
    if !hwFlags.isEmpty {
        print("  HW Flags:   \(hwFlags.map(\.summary).joined(separator: " · "))")
    }
    print(String(format: "  Battery:    %d%% SoC | %.1f%% Health (%d cycles) | Cell Δ: %@",
                 snap.battery.socMacOS, snap.battery.healthPercent, snap.battery.cycleCount,
                 snap.battery.cellImbalanceMv.map { "\($0) mV" } ?? "N/A"))
    print("  Bottleneck: \(intel.bottleneck.title) — \(intel.bottleneck.detail)")
    print("  Thermal:    \(snap.thermalPressure.rawValue) | Power Assertions: \(snap.powerAssertions.count)")
}
