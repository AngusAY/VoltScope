import ChargerCore
import SwiftUI

struct OverviewScoreView: View {
    let monitor: PowerTelemetryMonitor
    var onNavigate: ((SidebarSection) -> Void)? = nil
    @State private var expandedAxisID: String?
    @State private var probeStatusText: String?
    @State private var revealSerialLocally: Bool = false

    var body: some View {
        let snap = monitor.snapshot
        let intel = monitor.intelligence
        let bottleneckColor = severityColor(intel.bottleneck.severity)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 0. Precision Hero Instrument Header
                HStack(spacing: 16) {
                    ScoreArc(
                        score: monitor.score.totalScore,
                        grade: monitor.score.grade,
                        connected: snap.isExternalConnected,
                        size: 76
                    )

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(snap.isExternalConnected
                                 ? (snap.adapter?.displayTitle ?? L10n.tr("External Power"))
                                 : L10n.tr("Running on Battery"))
                                .font(.title2.weight(.semibold))
                                .lineLimit(1)

                            if let port = snap.activePowerPort {
                                StatusBadge(
                                    text: port.name.replacingOccurrences(of: "Port-", with: "")
                                        + (port.plugOrientation.map { $0 != "Unplugged" ? " · \($0)" : "" } ?? ""),
                                    color: .green
                                )
                            } else {
                                StatusBadge(text: L10n.tr("Unplugged"), color: .secondary)
                            }

                            if snap.isExternalConnected {
                                StatusBadge(
                                    text: monitor.score.verificationStatus.localizedLabel,
                                    color: monitor.score.verificationStatus == .stressVerified ? .green
                                        : (monitor.score.verificationStatus == .loadObserved ? .accentColor : .orange)
                                )
                            }
                        }

                        Text(monitor.score.headline)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        // Quick spec pills
                        HStack(spacing: 8) {
                            if let ad = snap.adapter {
                                metaPill(ad.familyName)
                                metaPill(L10n.tr("%d W Rated", ad.watts))
                                if let rdo = snap.activePortController?.activeContractRdo,
                                   let v = rdo.operatingVoltageV, let a = rdo.operatingCurrentA {
                                    metaPill(String(format: "PDO #%d · %.0fV × %.2fA", rdo.objectPosition, v, a))
                                }
                                if let mfg = ad.manufacturer, !mfg.isEmpty {
                                    metaPill(mfg)
                                }
                            } else {
                                metaPill("\(snap.battery.socMacOS)% SoC")
                                metaPill(L10n.tr("%.1f%% Health", snap.battery.healthPercent))
                                metaPill(L10n.tr("%d Cycles", snap.battery.cycleCount))
                            }
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 6) {
                            Button(L10n.tr("Port & Cable")) { onNavigate?(.cables) }
                            Button(L10n.tr("Power Profiles")) { onNavigate?(.pdos) }
                            Button(L10n.tr("Battery")) { onNavigate?(.battery) }
                        }
                        .controlSize(.small)

                        Text(L10n.tr("%@ · Target %d W", snap.macProfile.displayName, snap.macProfile.fastChargeTargetWatts))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.75)
                )

                // 1. Active Bottleneck Callout Banner
                HStack(alignment: .center, spacing: 12) {
                    StatusBadge(text: intel.bottleneck.localizedLimitingFactor, color: bottleneckColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(intel.bottleneck.title)
                            .font(.subheadline.weight(.semibold))
                        Text(intel.bottleneck.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    StatusBadge(text: intel.phase.localizedLabel, color: intel.phase == .fastCC ? .green : .secondary)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(
                    (intel.bottleneck.severity == "warning" || intel.bottleneck.severity == "critical")
                        ? bottleneckColor.opacity(0.08)
                        : Color(nsColor: .controlBackgroundColor)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(
                            (intel.bottleneck.severity == "warning" || intel.bottleneck.severity == "critical")
                                ? bottleneckColor.opacity(0.45)
                                : Color(nsColor: .separatorColor).opacity(0.75),
                            lineWidth: 0.75
                        )
                )

                // 2. Live Energy Flow Schematic + Apple Silicon Subsystem Breakdown
                InstrumentSection(
                    L10n.tr("Live Power Flow"),
                    trailing: snap.liveVbusVolts.map { v in
                        String(format: "VBUS %.2f V · IBUS %.2f A", v, snap.liveIbusAmps ?? 0)
                    } ?? L10n.tr("Battery Supply"),
                    helpTerm: .vbus
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        PowerFlowSchematicView(snapshot: snap, cRate: intel.currentCRate)
                        if let sub = monitor.extended.subsystemPower {
                            Divider()
                            SubsystemPowerStripView(breakdown: sub, totalSystemWatts: snap.liveSystemLoadWatts)
                        }
                    }
                }

                // 3. 24-Hour Battery Usage History & Top Power-Draining Processes
                HStack(alignment: .top, spacing: 12) {
                    InstrumentSection(L10n.tr("24-Hour Usage History"), trailing: L10n.tr("Green shade = AC Power")) {
                        VStack(alignment: .leading, spacing: 8) {
                            if !monitor.extended.usageHistory.isEmpty {
                                UsageHistoryBarChart(buckets: monitor.extended.usageHistory, height: 86)
                            } else {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text(L10n.tr("Reading macOS pmset power log…"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(height: 86)
                            }
                            if !monitor.extended.fans.isEmpty {
                                Divider()
                                HStack(spacing: 14) {
                                    ForEach(monitor.extended.fans) { fan in
                                        HStack(spacing: 5) {
                                            Image(systemName: "fanblades")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            Text("\(fan.name):")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            Text(String(format: "%.0f RPM", fan.currentRPM))
                                                .font(.system(.caption, design: .monospaced))
                                                .monospacedDigit()
                                        }
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }

                    InstrumentSection(
                        L10n.tr("Top Power-Draining Processes"),
                        trailing: L10n.tr("Est. CPU-weighted share of %.1f W", snap.liveSystemLoadWatts),
                        helpTerm: .assertions
                    ) {
                        if monitor.extended.topProcesses.isEmpty {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(L10n.tr("Sampling active processes…"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            VStack(spacing: 6) {
                                ForEach(monitor.extended.topProcesses.prefix(6)) { p in
                                    HStack(spacing: 6) {
                                        Text(p.name)
                                            .font(.caption)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        if p.hasSleepAssertion {
                                            StatusBadge(text: L10n.tr("Awake"), color: .orange)
                                        }
                                        Spacer()
                                        Text(String(format: "%5.1f%%", p.cpuPercent))
                                            .font(.system(.caption, design: .monospaced))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                        Text(String(format: "~%4.1f W", p.estimatedWatts))
                                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                                            .monospacedDigit()
                                            .frame(width: 56, alignment: .trailing)
                                    }
                                }
                            }
                        }
                    }
                }

                // 4. CC/CV Phase, ETA & Session Energy
                HStack(alignment: .top, spacing: 12) {
                    InstrumentSection(L10n.tr("Charging Phase & ETA"), trailing: intel.phase.localizedLabel, helpTerm: .ccCv) {
                        VStack(spacing: 6) {
                            KeyValueRow(L10n.tr("Current C-Rate"), String(format: "%+.2f C", intel.currentCRate), helpTerm: .cRate)
                            KeyValueRow(
                                L10n.tr("Ideal C-Rate"),
                                intel.idealCRate.map { String(format: "%.2f C", $0) } ?? L10n.tr("Not reported")
                            )
                            Divider()
                            if snap.isExternalConnected {
                                KeyValueRow(L10n.tr("ETA to 50%"), formatETA(intel.eta.minutesTo50))
                                KeyValueRow(L10n.tr("ETA to 80%"), formatETA(intel.eta.minutesTo80))
                                KeyValueRow(L10n.tr("ETA to 100%"), formatETA(intel.eta.minutesTo100 ?? snap.battery.avgTimeToFullMin))
                            } else if let rt = intel.runtimeProfile {
                                KeyValueRow(
                                    L10n.tr("At Current (%.1f W)", rt.currentLoadWatts),
                                    formatETA(rt.currentLoadMinutes),
                                    tint: .orange
                                )
                                KeyValueRow(L10n.tr("Light / Idle (6 W)"), formatETA(rt.lightLoadMinutes), tint: .green)
                                KeyValueRow(L10n.tr("Heavy Load (25 W)"), formatETA(rt.heavyLoadMinutes), tint: .secondary)
                            } else {
                                KeyValueRow(L10n.tr("ETA to 100%"), formatETA(snap.battery.avgTimeToFullMin))
                            }
                        }
                    }

                    InstrumentSection(L10n.tr("Session Energy, Efficiency & Cost")) {
                        VStack(spacing: 6) {
                            KeyValueRow(L10n.tr("Session Duration"), formatDuration(intel.energy.durationSeconds))
                            KeyValueRow(L10n.tr("Wall / DC-In Energy"), String(format: "%.2f Wh", intel.energy.wallInputWh))
                            KeyValueRow(L10n.tr("Stored in Battery"), String(format: "%.2f Wh", intel.energy.batteryStoredWh), tint: .green)
                            KeyValueRow(
                                intel.energy.isWasteHeatEstimated ? L10n.tr("Est. Mac Waste Heat (~8%)") : L10n.tr("Mac-Side Waste Heat"),
                                String(format: "%.2f Wh", intel.energy.wasteHeatWh),
                                tint: .orange,
                                helpTerm: .wasteHeatScope
                            )
                            if let eff = snap.telemetry.chargerEfficiencyPct, eff > 0 {
                                KeyValueRow(
                                    L10n.tr("Mac Stage Efficiency"),
                                    String(format: "%.1f%%", eff),
                                    tint: eff >= 85 ? .green : .orange,
                                    helpTerm: .chargerEfficiency
                                )
                            }
                            KeyValueRow(
                                L10n.tr("Est. Electricity Cost"),
                                String(format: "%@%.4f", intel.energy.costCurrencySymbol, intel.energy.estimatedCost)
                            )
                        }
                    }
                }

                // 5. Active Charge Limiter Control Strip (Opt-In Gate · Async Non-Blocking)
                InstrumentSection(
                    L10n.tr("Active Hardware Charge Limiter"),
                    trailing: monitor.chargeLimiter.isOptInEnabled ? monitor.chargeLimiter.mode.displayName : L10n.tr("Read-Only (Opt-In in Settings)"),
                    helpTerm: .chie
                ) {
                    if monitor.chargeLimiter.isOptInEnabled {
                        let targetPct = monitor.chargeLimiter.configuredTargetPct
                        let sailingDelta = monitor.chargeLimiter.configuredSailingDelta
                        let dischargePct = monitor.chargeLimiter.configuredDischargeTargetPct

                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 6) {
                                StatusBadge(
                                    text: monitor.chargeLimiter.isDaemonEnabled ? "Background Helper Active" : "Password Prompt Mode",
                                    color: monitor.chargeLimiter.isDaemonEnabled ? .green : .secondary
                                )
                                if let probe = monitor.chargeLimiter.lastProbe {
                                    StatusBadge(
                                        text: probe.supportsChargeInhibit ? "Inhibit (\(probe.chargeInhibitKey ?? "OK"))" : "Inhibit Unavailable",
                                        color: probe.supportsChargeInhibit ? .green : .secondary
                                    )
                                    StatusBadge(
                                        text: probe.supportsForceDischarge ? "Force Discharge (CHIE)" : "CHIE N/A",
                                        color: probe.supportsForceDischarge ? .accentColor : .secondary
                                    )
                                    StatusBadge(
                                        text: probe.supportsMagSafeLED ? "MagSafe LED (ACLC)" : "ACLC N/A",
                                        color: probe.supportsMagSafeLED ? .green : .secondary
                                    )
                                }
                                Spacer()
                            }

                            // Configurable Target Cap, Sailing Delta, Discharge Floor & MagSafe LED
                            HStack(spacing: 14) {
                                HStack(spacing: 6) {
                                    Text("Cap:")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Stepper(value: Binding(
                                        get: { monitor.chargeLimiter.configuredTargetPct },
                                        set: { monitor.chargeLimiter.configuredTargetPct = $0 }
                                    ), in: 50...95, step: 5) {
                                        Text("\(targetPct)%")
                                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                                            .monospacedDigit()
                                    }
                                }

                                HStack(spacing: 6) {
                                    Text("Sailing:")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Stepper(value: Binding(
                                        get: { monitor.chargeLimiter.configuredSailingDelta },
                                        set: { monitor.chargeLimiter.configuredSailingDelta = $0 }
                                    ), in: 0...15, step: 1) {
                                        Text("-\(sailingDelta)%")
                                            .font(.system(.caption, design: .monospaced))
                                            .monospacedDigit()
                                    }
                                }

                                HStack(spacing: 6) {
                                    Text("Discharge:")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Stepper(value: Binding(
                                        get: { monitor.chargeLimiter.configuredDischargeTargetPct },
                                        set: { monitor.chargeLimiter.configuredDischargeTargetPct = $0 }
                                    ), in: 20...95, step: 5) {
                                        Text("\(dischargePct)%")
                                            .font(.system(.caption, design: .monospaced))
                                            .monospacedDigit()
                                    }
                                }

                                Spacer()

                                if monitor.snapshot.smcSensors.aclcRaw != nil {
                                    HStack(spacing: 6) {
                                        ExplainedLabel("MagSafe LED:", term: .aclc, font: .caption)
                                            .foregroundStyle(.secondary)
                                        Picker("MagSafe LED", selection: Binding(
                                            get: { monitor.chargeLimiter.magSafeLEDMode },
                                            set: { newLED in
                                                Task {
                                                    let res = await monitor.chargeLimiter.setMagSafeLEDAsync(newLED, privileged: true)
                                                    probeStatusText = res.message
                                                    monitor.showToast(res.message)
                                                }
                                            }
                                        )) {
                                            Text("Auto").tag(AppleSMCClient.MagSafeLEDMode.auto)
                                            Text("Green").tag(AppleSMCClient.MagSafeLEDMode.green)
                                            Text("Amber").tag(AppleSMCClient.MagSafeLEDMode.amber)
                                            Text("Off").tag(AppleSMCClient.MagSafeLEDMode.off)
                                        }
                                        .labelsHidden()
                                        .frame(width: 82)
                                        .disabled(monitor.chargeLimiter.isHelperBusy)
                                    }
                                }
                            }
                            .controlSize(.small)

                            HStack(spacing: 8) {
                                Button(L10n.tr("%d%% Cap (Sailing)", targetPct)) {
                                    monitor.setChargeLimiterMode(.limit(targetPct: targetPct, sailingDelta: sailingDelta))
                                }
                                Button(L10n.tr("Pause Charge")) {
                                    monitor.setChargeLimiterMode(.paused)
                                }
                                Button(L10n.tr("Top-Up 100%")) {
                                    monitor.setChargeLimiterMode(.topUpTo100)
                                }
                                Button(L10n.tr("Force Discharge (%d%%)", dischargePct)) {
                                    monitor.setChargeLimiterMode(.forceDischarge(targetPct: dischargePct))
                                }
                                Spacer()
                                if monitor.chargeLimiter.isHelperBusy {
                                    ProgressView().controlSize(.small)
                                }
                                Button(L10n.tr("Probe SMC (Root)")) {
                                    Task {
                                        let caps = await monitor.chargeLimiter.probeHelperAsync(privileged: true)
                                        probeStatusText = caps.summary
                                        monitor.showToast(L10n.tr("SMC probe complete"))
                                    }
                                }
                                Button(L10n.tr("Emergency Reset SMC")) {
                                    Task {
                                        let res = await monitor.chargeLimiter.emergencyResetSMCAsync(privileged: true)
                                        probeStatusText = res.message
                                        monitor.showToast(res.message)
                                    }
                                }
                                .tint(.red)
                            }
                            .controlSize(.small)
                            .disabled(monitor.chargeLimiter.isHelperBusy)

                            if let suspended = monitor.chargeLimiter.autoActionSuspendedReason {
                                HStack(spacing: 8) {
                                    StatusBadge(text: L10n.tr("Auto-Action Paused"), color: .orange)
                                    Text(suspended)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    Spacer()
                                    Button(L10n.tr("Retry")) {
                                        monitor.chargeLimiter.clearAutoActionSuspension()
                                        monitor.refreshNow()
                                    }
                                    .controlSize(.mini)
                                }
                            }

                            Text(probeStatusText ?? monitor.chargeLimiter.lastStatusMessage)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(L10n.tr("All monitoring, scoring, and diagnostics run 100% read-only without sudo. Enable Active Charge Limiting in Settings (⌘,) to unlock SMC probe & hardware controls."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button(L10n.tr("Read-Only SMC Probe")) {
                                    Task {
                                        let caps = await monitor.chargeLimiter.probeHelperAsync(privileged: false)
                                        probeStatusText = caps.summary
                                    }
                                }
                                .controlSize(.small)
                                .disabled(monitor.chargeLimiter.isHelperBusy)
                            }
                            if let status = probeStatusText {
                                Text(status)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                // 6. Cable & Power Match Summary + Adapter Identity & Protocol Details
                HStack(alignment: .top, spacing: 12) {
                    InstrumentSection(L10n.tr("Cable & Power Match"), trailing: monitor.cableAdvice.cableTier, helpTerm: .emarker) {
                        VStack(alignment: .leading, spacing: 6) {
                            KeyValueRow(L10n.tr("Power Match"), monitor.cableAdvice.specHonestyStatus)
                            KeyValueRow(L10n.tr("Plug Orientation"), monitor.cableAdvice.orientation, helpTerm: .orientation)
                            ForEach(monitor.cableAdvice.findings, id: \.self) { finding in
                                Text("• \(finding)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if let ad = snap.adapter, snap.isExternalConnected {
                        let activeFed = snap.activePortController.flatMap { pc in
                            snap.fedDetails.first { $0.portIndex == pc.portIndex }
                        } ?? snap.fedDetails.first { $0.externalConnected } ?? snap.fedDetails.first { $0.pdSpecRevision > 0 }
                        let activeSop: CableEMarkerInfo? = {
                            guard let port = snap.activePowerPort else { return nil }
                            let short = port.name.replacingOccurrences(of: "Port-", with: "")
                            return monitor.extended.cableEMarkers.first { $0.portName == port.name || $0.portName.contains(short) }
                        }()
                        let resolvedVID: UInt16? = {
                            if let v = activeFed?.vendorID, v != 0 { return v }
                            if let v = activeSop?.vendorID, v != 0 { return v }
                            return nil
                        }()
                        let resolvedPID: UInt16? = {
                            if let p = activeFed?.productID, p != 0 { return p }
                            if let p = activeSop?.productID, p != 0 { return p }
                            return nil
                        }()
                        let resolvedMake: String = {
                            if let m = ad.manufacturer, !m.isEmpty { return m }
                            if let vid = resolvedVID, let name = USBVendorDatabase.vendorName(for: vid) {
                                return USBVendorDatabase.isPDControllerChipVendor(vid) ? "\(name) (PD Controller IC)" : name
                            }
                            return "Not broadcast by charger"
                        }()
                        let nameAndDesc: String = {
                            let title = ad.name ?? ad.displayTitle
                            if let d = ad.description, !d.isEmpty, d.lowercased() != title.lowercased() {
                                return "\(title) · \(d)"
                            }
                            return title
                        }()
                        let serialDisplay: String = {
                            guard let s = ad.serialString, !s.isEmpty else { return "Not reported" }
                            if revealSerialLocally { return s }
                            return monitor.redactSerialsOnExport ? "••••\(s.suffix(4))" : s
                        }()
                        let vidPidDisplay: String = {
                            guard resolvedVID != nil || resolvedPID != nil else { return "Not broadcast" }
                            let vStr = resolvedVID.map { String(format: "0x%04X", $0) } ?? "—"
                            let pStr = resolvedPID.map { String(format: "0x%04X", $0) } ?? "—"
                            let vName = resolvedVID.flatMap { USBVendorDatabase.vendorName(for: $0) }.map { " (\($0))" } ?? ""
                            let xidStr = activeSop?.xidCertID.flatMap { $0 != 0 ? String(format: " · XID 0x%08X", $0) : nil } ?? ""
                            return "\(vStr) / \(pStr)\(vName)\(xidStr)"
                        }()

                        InstrumentSection(
                            L10n.tr("Adapter Identity & Protocol Metadata"),
                            trailing: ad.sharedSource ? L10n.tr("Shared Multi-Port") : L10n.tr("Dedicated Source")
                        ) {
                            VStack(alignment: .leading, spacing: 5) {
                                KeyValueRow(L10n.tr("Make / Manufacturer"), resolvedMake)
                                KeyValueRow(L10n.tr("Name / Description"), nameAndDesc)
                                KeyValueRow(
                                    L10n.tr("Model / Adapter ID"),
                                    "\(ad.model ?? "—") · \(ad.adapterID.map { "\($0) (0x\(String($0, radix: 16, uppercase: true)))" } ?? "—")"
                                )
                                if ad.fwVersion != nil || ad.hwVersion != nil {
                                    KeyValueRow(
                                        L10n.tr("Firmware / Hardware Rev"),
                                        "FW \(ad.fwVersion ?? "—") · HW \(ad.hwVersion ?? "—")"
                                    )
                                }
                                if ad.adapterPowerTier != nil || ad.pmuConfigurationMa != nil {
                                    KeyValueRow(
                                        L10n.tr("Power Tier / PMU Config"),
                                        "\(ad.adapterPowerTier.map { "Tier \($0)" } ?? "—") · \(ad.pmuConfigurationMa.map { "\($0) mA" } ?? "—")"
                                    )
                                }
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(L10n.tr("Serial Number"))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 8)
                                    Text(serialDisplay)
                                        .font(.system(.subheadline, design: .monospaced))
                                        .monospacedDigit()
                                    if let s = ad.serialString, !s.isEmpty {
                                        Button {
                                            revealSerialLocally.toggle()
                                        } label: {
                                            Image(systemName: revealSerialLocally ? "eye.slash" : "eye")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                        .help(revealSerialLocally ? L10n.tr("Mask serial number") : L10n.tr("Reveal serial number locally"))
                                    }
                                }
                                KeyValueRow(L10n.tr("USB-PD VID / PID"), vidPidDisplay)
                                KeyValueRow(
                                    L10n.tr("PD Spec Rev / DRP"),
                                    "\(activeFed.map { $0.pdSpecRevision > 0 ? "PD \($0.pdSpecRevision + 1).0" : "—" } ?? "—") · \(activeFed?.dualRolePower == true ? L10n.tr("DRP (Hub/Bank)") : L10n.tr("Dedicated Source"))",
                                    helpTerm: .drp
                                )
                                KeyValueRow(
                                    L10n.tr("Shared Multi-Port"),
                                    ad.sharedSource ? L10n.tr("Yes (Dynamic Split)") : L10n.tr("No"),
                                    tint: ad.sharedSource ? .orange : .green,
                                    helpTerm: .sharedSource
                                )
                                if ad.isWireless {
                                    KeyValueRow(L10n.tr("Power Delivery Mode"), L10n.tr("Wireless"), tint: .accentColor)
                                }
                                if !ad.usbHvcMenu.isEmpty {
                                    let activeIdx = ad.usbHvcIndex
                                    let menuSummary = ad.usbHvcMenu.map { item in
                                        let mark = (activeIdx == item.index) ? "★" : ""
                                        return String(format: "%@%.0fV/%.2fA", mark, Double(item.maxVoltageMv) / 1000.0, Double(item.maxCurrentMa) / 1000.0)
                                    }.joined(separator: ", ")
                                    KeyValueRow(L10n.tr("HVC Voltage Ladder"), menuSummary)
                                }
                            }
                        }
                    }
                }

                // 7. Full-Row Clickable Expandable 5-Axis Charger Quality Scorecard
                InstrumentSection(
                    L10n.tr("Charger Score Breakdown"),
                    trailing: snap.isExternalConnected
                        ? L10n.tr("%d/100 · Grade %@ · %@", monitor.score.totalScore, monitor.score.grade.rawValue, monitor.score.verificationStatus.localizedLabel)
                        : L10n.tr("On Battery — Connect Charger to Score"),
                    helpTerm: .scoreScope
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        // Always-visible Key Takeaways / Deductions + Scope Disclaimer
                        if snap.isExternalConnected {
                            VStack(alignment: .leading, spacing: 4) {
                                if !monitor.score.topDeductions.isEmpty {
                                    ForEach(monitor.score.topDeductions, id: \.self) { item in
                                        HStack(alignment: .top, spacing: 6) {
                                            Image(systemName: item.contains("No deductions") ? "checkmark.circle" : "info.circle")
                                                .font(.caption)
                                                .foregroundStyle(item.contains("No deductions") ? .green : .orange)
                                                .padding(.top, 1)
                                            Text(item)
                                                .font(.caption)
                                                .foregroundStyle(.primary)
                                        }
                                    }
                                }
                                HStack(alignment: .top, spacing: 5) {
                                    Image(systemName: "shield.lefthalf.filled")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.top, 1)
                                    Text(monitor.score.scopeDisclaimer)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: .windowBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5)
                            )
                        }

                        VStack(spacing: 0) {
                            ForEach(Array(monitor.score.axes.enumerated()), id: \.element.id) { idx, axis in
                                if idx > 0 { Divider() }
                                ExpandableScoreAxisRow(
                                    axis: axis,
                                    isConnected: snap.isExternalConnected,
                                    isExpanded: expandedAxisID == axis.id,
                                    onToggle: {
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            expandedAxisID = (expandedAxisID == axis.id) ? nil : axis.id
                                        }
                                    }
                                )
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func metaPill(_ text: String) -> some View {
        Text(text)
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.8), lineWidth: 0.5)
            )
    }

    private func formatETA(_ mins: Int?) -> String {
        guard let m = mins else { return "—" }
        if m == 0 { return L10n.tr("Reached") }
        if m < 60 { return L10n.tr("%d min", m) }
        return "\(m / 60)h \(m % 60)m"
    }

    private func formatDuration(_ sec: Double) -> String {
        let s = Int(sec)
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
}

/// Full-row clickable scorecard row replacing macOS SwiftUI's tiny-chevron DisclosureGroup.
private struct ExpandableScoreAxisRow: View {
    let axis: ScoreAxis
    let isConnected: Bool
    let isExpanded: Bool
    let onToggle: () -> Void
    @State private var isHovered: Bool = false

    private var displayedScore: Int {
        isConnected ? axis.score : 0
    }

    private var barColor: Color {
        guard isConnected else { return .secondary }
        let ratio = axis.maxScore > 0 ? Double(axis.score) / Double(axis.maxScore) : 0
        return ratio >= 0.85 ? .green : (ratio >= 0.65 ? .accentColor : (ratio >= 0.4 ? .orange : .red))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 14, alignment: .center)

                    Text(axis.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    Spacer()

                    ProgressView(value: Double(displayedScore), total: Double(axis.maxScore))
                        .tint(barColor)
                        .frame(width: 130)

                    Text(isConnected ? "\(axis.score)/\(axis.maxScore)" : "—/\(axis.maxScore)")
                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(barColor)
                        .frame(width: 56, alignment: .trailing)
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.05) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    if !isConnected {
                        Text("• Connect an external USB-PD or MagSafe charger to evaluate \(axis.name.lowercased()).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(axis.notes, id: \.self) { note in
                            Text("• \(note)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 28)
                .padding(.trailing, 8)
                .padding(.top, 2)
                .padding(.bottom, 10)
            }
        }
    }
}
