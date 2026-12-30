import ChargerCore
import Charts
import SwiftUI

struct DiagnosticLabTimelineView: View {
    let monitor: PowerTelemetryMonitor
    @State private var selectedToolTab: Int = 0
    @State private var eventFilter: TelemetryEventCategory? = nil
    @State private var rawSearchText: String = ""
    @State private var selectedRawID: String?
    @State private var exportNotice: String?

    private var filteredEvents: [TelemetryEvent] {
        guard let f = eventFilter else { return monitor.events }
        return monitor.events.filter { $0.category == f }
    }

    private var filteredRawEntries: [RawRegistryEntry] {
        let q = rawSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return monitor.snapshot.rawEntries }
        return monitor.snapshot.rawEntries.filter {
            $0.key.localizedCaseInsensitiveContains(q)
                || $0.source.localizedCaseInsensitiveContains(q)
                || $0.value.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Testing Tools Workbench
                InstrumentSection(L10n.tr("Testing Tools")) {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker(L10n.tr("Bench Tool"), selection: $selectedToolTab) {
                            Text(L10n.tr("USB Accessory Meter (ΔW)")).tag(0)
                            Text(L10n.tr("Multi-Port Splitter")).tag(1)
                            Text(L10n.tr("Port Health Sweep")).tag(2)
                            Text(L10n.tr("Charging Curve")).tag(3)
                            Text(L10n.tr("Cable A/B & Flip")).tag(4)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)

                        Divider()

                        switch selectedToolTab {
                        case 0:
                            accessoryPowerMeterPanel
                        case 1:
                            multiPortSplitterPanel
                        case 2:
                            portHealthSweepPanel
                        case 3:
                            chargingCurvePanel
                        default:
                            cableABAndFlipPanel
                        }
                    }
                }

                // 2. Diagnostic Export
                InstrumentSection(
                    L10n.tr("Export Diagnostic Report"),
                    trailing: monitor.redactSerialsOnExport ? L10n.tr("Serial Redaction ON") : L10n.tr("Serial Redaction OFF")
                ) {
                    HStack(spacing: 10) {
                        Toggle(L10n.tr("Redact Serial Numbers & UUIDs"), isOn: Binding(
                            get: { monitor.redactSerialsOnExport },
                            set: { monitor.redactSerialsOnExport = $0 }
                        ))
                        .toggleStyle(.checkbox)

                        Spacer()

                        Button(L10n.tr("Copy Markdown Report (⇧⌘C)")) {
                            let md = DiagnosticReportExporter.exportMarkdown(
                                snapshot: monitor.snapshot,
                                score: monitor.score,
                                intelligence: monitor.intelligence,
                                redactSerialNumbers: monitor.redactSerialsOnExport
                            )
                            AlertAndLaunchManager.shared.copyToClipboard(md)
                            exportNotice = L10n.tr("Copied Markdown report to clipboard.")
                            monitor.showToast(L10n.tr("Copied Markdown report to clipboard"))
                        }
                        Button(L10n.tr("Save JSON Snapshot…")) {
                            let json = DiagnosticReportExporter.exportJSON(
                                snapshot: monitor.snapshot,
                                redactSerialNumbers: monitor.redactSerialsOnExport
                            )
                            AlertAndLaunchManager.shared.saveTextFile(defaultFilename: "voltscope-snapshot.json", content: json)
                            exportNotice = L10n.tr("Saved JSON snapshot.")
                            monitor.showToast(L10n.tr("Export dialog opened"))
                        }
                    }
                    .controlSize(.small)
                    if let notice = exportNotice {
                        Text(notice).font(.caption).foregroundStyle(.green)
                    }
                }

                // 2.5 macOS Sleep & Power Settings
                InstrumentSection(L10n.tr("macOS Sleep & Power Settings"), helpTerm: .powerNap) {
                    let p = monitor.extended.powerPolicy
                    HStack(spacing: 24) {
                        VStack(spacing: 5) {
                            KeyValueRow(L10n.tr("Low Power Mode (Batt / AC)"), "\(p.lowPowerModeBattery ? L10n.tr("On") : L10n.tr("Off")) / \(p.lowPowerModeAC ? L10n.tr("On") : L10n.tr("Off"))")
                            KeyValueRow(L10n.tr("Power Nap (Batt / AC)"), "\(p.powerNapBattery ? L10n.tr("On") : L10n.tr("Off")) / \(p.powerNapAC ? L10n.tr("On") : L10n.tr("Off"))", helpTerm: .powerNap)
                        }
                        Divider().frame(height: 44)
                        VStack(spacing: 5) {
                            KeyValueRow(L10n.tr("Hibernate Mode"), L10n.tr("Mode %d", p.hibernateMode), helpTerm: .hibernate)
                            KeyValueRow(L10n.tr("Display Sleep (Batt / AC)"), "\(p.displaySleepBatteryMin) min / \(p.displaySleepACMin) min")
                        }
                        Divider().frame(height: 44)
                        VStack(spacing: 5) {
                            KeyValueRow(L10n.tr("Wake on Network (AC)"), p.wakeOnNetworkAC ? L10n.tr("Enabled") : L10n.tr("Off"))
                            KeyValueRow(L10n.tr("pmset Estimate"), p.pmsetTimeRemainingText ?? "—")
                        }
                    }
                }

                // 3. Apps Preventing Sleep & Thermal Inspector
                InstrumentSection(
                    L10n.tr("Apps Preventing Sleep"),
                    trailing: L10n.tr("%d active · Thermal: %@", monitor.snapshot.powerAssertions.count, L10n.tr(monitor.snapshot.thermalPressure.rawValue)),
                    helpTerm: .assertions
                ) {
                    if monitor.snapshot.powerAssertions.isEmpty {
                        Text(L10n.tr("No active sleep/power assertions."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Table(monitor.snapshot.powerAssertions) {
                            TableColumn(L10n.tr("Process"), value: \.processName)
                                .width(min: 120, ideal: 160)
                            TableColumn("PID") { a in
                                Text("\(a.pid)").font(.system(.caption, design: .monospaced)).monospacedDigit()
                            }
                            .width(60)
                            TableColumn(L10n.tr("Assertion Type"), value: \.assertionType)
                                .width(min: 160, ideal: 210)
                            TableColumn(L10n.tr("Reason / Name"), value: \.assertionName)
                        }
                        .tableStyle(.inset(alternatesRowBackgrounds: true))
                        .frame(minHeight: 150, maxHeight: 220)
                    }
                }

                // 4. Filterable Session Event Timeline
                InstrumentSection(L10n.tr("Session Event Timeline"), trailing: L10n.tr("%d events", filteredEvents.count)) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Picker(L10n.tr("Category"), selection: $eventFilter) {
                                Text(L10n.tr("All")).tag(TelemetryEventCategory?.none)
                                ForEach(TelemetryEventCategory.allCases, id: \.self) { cat in
                                    Text(cat.localizedLabel).tag(TelemetryEventCategory?.some(cat))
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 460)
                            Spacer()
                            Button(L10n.tr("Clear Timeline")) { monitor.clearTimeline() }
                                .controlSize(.small)
                        }

                        if filteredEvents.isEmpty {
                            Text(L10n.tr("No events recorded yet. Plug/unplug chargers, renegotiate PDOs, or run a stress test."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Table(filteredEvents) {
                                TableColumn(L10n.tr("Time")) { ev in
                                    Text(ev.timestamp.formatted(date: .omitted, time: .standard))
                                        .font(.system(.caption, design: .monospaced))
                                        .monospacedDigit()
                                }
                                .width(85)
                                TableColumn(L10n.tr("Category")) { ev in
                                    Text(ev.category.localizedLabel).font(.caption)
                                }
                                .width(90)
                                TableColumn(L10n.tr("Event"), value: \.title)
                                    .width(min: 160, ideal: 220)
                                TableColumn(L10n.tr("Detail"), value: \.detail)
                            }
                            .tableStyle(.inset(alternatesRowBackgrounds: true))
                            .frame(minHeight: 140, maxHeight: 200)
                        }
                    }
                }

                // 5. Searchable Raw IOKit & AppleSMC Inspector
                InstrumentSection(L10n.tr("Raw IOKit & AppleSMC Key Inspector"), trailing: L10n.tr("%d keys", filteredRawEntries.count)) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField(L10n.tr("Filter by source, key, or value (e.g. TB0T, VBUS, CycleCount)…"), text: $rawSearchText)
                            .textFieldStyle(.roundedBorder)
                        Table(filteredRawEntries, selection: $selectedRawID) {
                            TableColumn(L10n.tr("Source"), value: \.source)
                                .width(min: 120, ideal: 155)
                            TableColumn(L10n.tr("Key")) { item in
                                Text(item.key).font(.system(.caption, design: .monospaced))
                            }
                            .width(min: 150, ideal: 220)
                            TableColumn(L10n.tr("Value")) { item in
                                Text(item.value).font(.system(.caption, design: .monospaced)).monospacedDigit()
                            }
                        }
                        .tableStyle(.inset(alternatesRowBackgrounds: true))
                        .frame(minHeight: 180, maxHeight: 260)
                        .contextMenu(forSelectionType: String.self) { ids in
                            if let id = ids.first, let entry = filteredRawEntries.first(where: { $0.id == id }) {
                                Button("Copy Value (\(entry.value.prefix(24)))") {
                                    AlertAndLaunchManager.shared.copyToClipboard(entry.value)
                                    monitor.showToast("Copied \(entry.key) value")
                                }
                                Button("Copy Key = Value") {
                                    AlertAndLaunchManager.shared.copyToClipboard("\(entry.source).\(entry.key) = \(entry.value)")
                                    monitor.showToast("Copied \(entry.key)")
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - Bench Tool 1: USB Accessory Power Meter (ΔW via AppleSMC PSTR)

    private var accessoryPowerMeterPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusBadge(
                    text: monitor.accessoryMeterPhase.rawValue,
                    color: monitor.accessoryMeterPhase == .completed ? .green
                        : (monitor.accessoryMeterPhase == .readyForDevice ? .accentColor : .secondary)
                )
                Button("1. Capture 5s Baseline") {
                    monitor.startAccessoryBaseline()
                }
                .buttonStyle(.borderedProminent)
                .disabled(monitor.accessoryMeterPhase == .capturingBaseline || monitor.accessoryMeterPhase == .measuringDevice)

                Button("2. Measure Plugged Device (6s)") {
                    monitor.startAccessoryMeasurement()
                }
                .disabled(monitor.accessoryBaselineMeanW == nil || monitor.accessoryMeterPhase == .capturingBaseline || monitor.accessoryMeterPhase == .measuringDevice)

                Button("Reset") {
                    monitor.resetAccessoryMeter()
                }
                Spacer()
                if monitor.accessoryMeterPhase == .capturingBaseline || monitor.accessoryMeterPhase == .measuringDevice {
                    ProgressView(value: monitor.accessoryMeterProgress)
                        .frame(width: 120)
                }
            }
            .controlSize(.small)

            Text("Measure real power draw of any USB light, fan, phone, SSD, or hub plugged into your Mac using AppleSMC system power delta (ΔPSTR). Keep heavy apps idle during the 5s baseline for best ±0.3 W accuracy.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let baseW = monitor.accessoryBaselineMeanW {
                InstrumentReadoutStrip {
                    MetricCell(
                        "Baseline System",
                        value: String(format: "%.2f W", baseW),
                        detail: monitor.accessoryBaselineNoiseW.map { String(format: "Noise ±%.2f W", $0) }
                    )
                    Divider()
                    MetricCell(
                        "Live Device ΔW",
                        value: monitor.accessoryLiveDeltaW.map { String(format: "+%.2f W", $0) } ?? "—",
                        detail: monitor.accessoryLiveDeltaW.map { String(format: "~%.0f mA @ 5V", ($0 / 5.0) * 1000.0) },
                        tint: (monitor.accessoryLiveDeltaW ?? 0) > 0.2 ? .green : .secondary
                    )
                    Divider()
                    let fullWh = max(10.0, monitor.snapshot.battery.fullPackWh)
                    let liveDrainPct = ((monitor.accessoryLiveDeltaW ?? 0) / fullWh) * 100.0
                    MetricCell(
                        "Battery Impact",
                        value: String(format: "%.1f%%/hr", liveDrainPct),
                        detail: String(format: "Pack %.0f Wh", fullWh),
                        tint: liveDrainPct > 10 ? .orange : .primary
                    )
                }
            }

            if let r = monitor.lastAccessoryReading {
                HStack(spacing: 8) {
                    StatusBadge(
                        text: "\(r.confidence) Confidence",
                        color: r.confidence == "High" ? .green : (r.confidence == "Medium" ? .accentColor : .orange)
                    )
                    Text(r.summary)
                        .font(.system(.caption, design: .monospaced))
                    Spacer()
                    Text(String(format: "%@%.4f/hr", monitor.currencySymbol, r.hourlyElectricityCost))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Bench Tool 2: Multi-Port Charger Splitter Test

    private var multiPortSplitterPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusBadge(
                    text: monitor.splitterPhase.rawValue,
                    color: monitor.splitterPhase == .completed ? .green
                        : (monitor.splitterPhase == .watching ? .orange : .secondary)
                )
                Button("1. Capture Port 1 Baseline") {
                    monitor.captureSplitterBaseline()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!monitor.snapshot.isExternalConnected || monitor.splitterPhase == .watching)

                Button("2. Watch 15s (Plug 2nd Device Now)") {
                    monitor.startSplitterWatch(durationSeconds: 15)
                }
                .disabled(monitor.splitterBaselineWatts == nil || monitor.splitterPhase == .watching)

                Button("Reset") {
                    monitor.resetSplitterTest()
                }
                Spacer()
                if monitor.splitterPhase == .watching {
                    ProgressView(value: monitor.splitterProgress)
                        .frame(width: 120)
                }
            }
            .controlSize(.small)

            Text("Tests multi-port GaN chargers: capture Port 1 alone, then click Watch and plug a phone, tablet, or USB light into Port 2 of the same brick to measure wattage drop and renegotiation blackout duration.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let baseW = monitor.splitterBaselineWatts {
                KeyValueRow("Port 1 Baseline", String(format: "%.0f W negotiated (live %.1f W)", baseW, monitor.snapshot.liveInputWatts))
            }

            if let v = monitor.lastSplitterVerdict {
                HStack(spacing: 8) {
                    StatusBadge(text: v.passed ? "SEAMLESS" : "SPLIT / RESET", color: v.passed ? .green : .orange)
                    Text(v.summary)
                        .font(.system(.caption, design: .monospaced))
                    Spacer()
                }
            }
        }
    }

    // MARK: - Bench Tool 3: Port-by-Port MacBook Health Sweep

    private var portHealthSweepPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button("Capture Active Port") {
                    monitor.captureCurrentPortForSweep()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!monitor.snapshot.isExternalConnected)

                Button("Clear Sweep") {
                    monitor.clearPortSweep()
                }
                .disabled(monitor.portSweepEntries.isEmpty)

                Spacer()
                if let active = monitor.snapshot.activePowerPort {
                    StatusBadge(text: "Active: \(active.name.replacingOccurrences(of: "Port-", with: ""))", color: .green)
                } else {
                    StatusBadge(text: "Connect Charger", color: .secondary)
                }
            }
            .controlSize(.small)

            Text("Plug the exact same charger and cable into each USB-C / MagSafe port one by one and click Capture to isolate a worn MacBook port vs. a bad cable.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let report = monitor.portSweepReport {
                HStack(spacing: 8) {
                    StatusBadge(
                        text: report.isConsistent ? "Consistent" : "Outlier Detected",
                        color: report.isConsistent ? .green : .orange
                    )
                    Text(report.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !monitor.portSweepEntries.isEmpty {
                Table(monitor.portSweepEntries) {
                    TableColumn("Port", value: \.portName)
                        .width(min: 90, ideal: 110)
                    TableColumn("Negotiated") { e in
                        Text(String(format: "%.0f W", e.negotiatedWatts)).font(.system(.body, design: .monospaced))
                    }
                    .width(80)
                    TableColumn("VBUS / IBUS") { e in
                        Text(String(format: "%.2f V · %.2f A", e.vbusV, e.ibusA)).font(.system(.caption, design: .monospaced))
                    }
                    .width(min: 110, ideal: 130)
                    TableColumn("Orientation", value: \.orientation)
                        .width(min: 95, ideal: 115)
                    TableColumn("PD Faults / USB-3 Err") { e in
                        Text("\(e.faultCount) / \(e.usb3LinkFailures)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle((e.faultCount + e.usb3LinkFailures) > 0 ? Color.orange : Color.secondary)
                    }
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .frame(minHeight: 110, maxHeight: 165)
            }
        }
    }

    // MARK: - Bench Tool 4: Charging Curve Recorder (SoC% vs Watts & Temp)

    private var chargingCurvePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(monitor.isRecordingCurve ? "Pause Recording" : "Start Curve Recording") {
                    monitor.toggleCurveRecording()
                }
                .buttonStyle(.borderedProminent)

                Button("Export Curve CSV…") {
                    AlertAndLaunchManager.shared.saveTextFile(
                        defaultFilename: "voltscope-charging-curve.csv",
                        content: monitor.exportCurveCSV()
                    )
                    monitor.showToast("Exported charging curve CSV")
                }
                .disabled(monitor.chargingCurvePoints.isEmpty)

                Button("Clear") {
                    monitor.clearCurveRecording()
                }
                .disabled(monitor.chargingCurvePoints.isEmpty)

                Spacer()
                StatusBadge(
                    text: monitor.isRecordingCurve ? "Recording (\(monitor.chargingCurvePoints.count) pts)" : "\(monitor.chargingCurvePoints.count) pts",
                    color: monitor.isRecordingCurve ? .green : .secondary
                )
            }
            .controlSize(.small)

            if let summary = monitor.chargingCurveSummary {
                Text(summary.summary)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary)
            } else {
                Text("Records battery charge watts and cell temperature against SoC% to visualize your Mac's real CC → CV taper curve and detect the exact fast-charge knee point.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if monitor.chargingCurvePoints.count >= 2 {
                Chart(monitor.chargingCurvePoints) { pt in
                    LineMark(
                        x: .value("SoC %", pt.socPercent),
                        y: .value("Battery W", max(0, pt.batteryWatts)),
                        series: .value("Series", "Charge W")
                    )
                    .foregroundStyle(Color.green)
                    .lineStyle(StrokeStyle(lineWidth: 2))

                    LineMark(
                        x: .value("SoC %", pt.socPercent),
                        y: .value("Temp °C", pt.batteryTempC),
                        series: .value("Series", "Temp °C")
                    )
                    .foregroundStyle(Color.orange)
                    .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                }
                .chartXAxisLabel("Battery State of Charge (%)")
                .chartYAxisLabel("Watts (Green) / Temp °C (Orange)")
                .frame(height: 155)
            }
        }
    }

    // MARK: - Bench Tool 5: Cable A/B & USB-C Flip Test Wizards

    private var cableABAndFlipPanel: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Cable A/B Comparison")
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 8) {
                    Button("Capture Cable A") {
                        monitor.cableASample = monitor.captureCableSample(label: "Cable A")
                    }
                    .disabled(!monitor.snapshot.isExternalConnected)
                    Button("Capture Cable B") {
                        monitor.cableBSample = monitor.captureCableSample(label: "Cable B")
                    }
                    .disabled(!monitor.snapshot.isExternalConnected)
                    Button("Clear") {
                        monitor.cableASample = nil
                        monitor.cableBSample = nil
                    }
                }
                .controlSize(.small)

                if let a = monitor.cableASample {
                    KeyValueRow("Cable A", String(format: "%.0f W · %.2f V · %.2f A", a.negotiatedWatts, a.vbusV, a.ibusA))
                }
                if let b = monitor.cableBSample {
                    KeyValueRow("Cable B", String(format: "%.0f W · %.2f V · %.2f A", b.negotiatedWatts, b.vbusV, b.ibusA))
                }
                if let a = monitor.cableASample, let b = monitor.cableBSample {
                    let cmp = CableABComparison.compare(a: a, b: b)
                    HStack(spacing: 8) {
                        StatusBadge(
                            text: cmp.winnerLabel == "Inconclusive" ? "Inconclusive (Load Mismatch)" : "Winner: \(cmp.winnerLabel)",
                            color: cmp.winnerLabel == "Inconclusive" ? .orange : (cmp.winnerLabel == "Tie" ? .accentColor : .green)
                        )
                        Text(String(format: "Load ΔI: %.2f A", cmp.currentDeltaA))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(cmp.isLoadComparable ? Color.secondary : Color.orange)
                    }
                    Text(cmp.summary)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(cmp.winnerLabel == "Inconclusive" ? Color.orange : Color.green)
                } else {
                    Text("Plug in Cable A, click Capture, swap to Cable B under a similar load/SoC (ΔI ≤ 0.4 A), then click Capture to compare VBUS & wattage accurately.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                ExplainedLabel("USB-C Flip Test (CC1 vs CC2)", term: .orientation, font: .subheadline.weight(.semibold))
                HStack(spacing: 8) {
                    Button("Capture Side A") {
                        monitor.flipSideASample = monitor.captureCableSample(label: "Side A")
                    }
                    .disabled(!monitor.snapshot.isExternalConnected)
                    Button("Flip 180° & Capture B") {
                        monitor.flipSideBSample = monitor.captureCableSample(label: "Side B")
                    }
                    .disabled(!monitor.snapshot.isExternalConnected)
                    Button("Clear") {
                        monitor.flipSideASample = nil
                        monitor.flipSideBSample = nil
                    }
                }
                .controlSize(.small)
                if let activePort = monitor.snapshot.activePowerPort {
                    KeyValueRow("Live Port / Side", "\(activePort.name.replacingOccurrences(of: "Port-", with: "")) · \(activePort.plugOrientation ?? "—")")
                }

                if let a = monitor.flipSideASample, let b = monitor.flipSideBSample {
                    let res = FlipTestResult.evaluate(sideA: a, sideB: b)
                    StatusBadge(text: res.isSymmetric ? "Symmetric" : "Asymmetric", color: res.isSymmetric ? .green : .orange)
                    Text(res.summary)
                        .font(.system(.caption, design: .monospaced))
                } else {
                    Text("Detects asymmetric USB-C connector wear or faulty CC1/CC2 pins by comparing both orientations.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
