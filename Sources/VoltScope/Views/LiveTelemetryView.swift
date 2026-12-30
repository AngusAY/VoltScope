import ChargerCore
import Charts
import SwiftUI

struct LiveTelemetryView: View {
    let monitor: PowerTelemetryMonitor
    @State private var windowSeconds: Double = 180 // 60, 180, 0 (All)
    @State private var selectedTimestamp: Date?
    @State private var showThermalFanStrip: Bool = false

    private var visibleHistory: [TelemetryPoint] {
        guard windowSeconds > 0, let latest = monitor.history.last?.timestamp else {
            return monitor.history
        }
        let cutoff = latest.addingTimeInterval(-windowSeconds)
        return monitor.history.filter { $0.timestamp >= cutoff }
    }

    private var hoveredPoint: TelemetryPoint? {
        guard let target = selectedTimestamp, !visibleHistory.isEmpty else { return nil }
        return visibleHistory.min {
            abs($0.timestamp.timeIntervalSince(target)) < abs($1.timestamp.timeIntervalSince(target))
        }
    }

    private var vbusDomain: ClosedRange<Double> {
        let valid = visibleHistory.map(\.vbusVolts).filter { $0 > 1.0 }
        let nominal = monitor.stability.nominalVbusV ?? valid.last ?? 20.0
        let baseLow = nominal * 0.92
        let baseHigh = nominal * 1.08
        let minVal = min(baseLow, (valid.min() ?? baseLow) - 0.3)
        let maxVal = max(baseHigh, (valid.max() ?? baseHigh) + 0.3)
        return max(0, minVal)...max(minVal + 1.0, maxVal)
    }

    private var tempDomain: ClosedRange<Double> {
        let valid = visibleHistory.map(\.batteryTempC).filter { $0 > 5.0 }
        guard let lo = valid.min(), let hi = valid.max() else { return 20...45 }
        let mid = (lo + hi) / 2.0
        let halfSpan = max(3.0, (hi - lo) / 2.0 + 1.5)
        return (mid - halfSpan)...(mid + halfSpan)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 0. Oscilloscope Capture Control Bar
                HStack(spacing: 10) {
                    Picker(L10n.tr("Window"), selection: $windowSeconds) {
                        Text(L10n.tr("1 min")).tag(60.0)
                        Text(L10n.tr("3 min")).tag(180.0)
                        Text(L10n.tr("All (%d pts)", monitor.history.count)).tag(0.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 280)

                    Spacer()

                    Button {
                        monitor.isHistoryPaused.toggle()
                        monitor.showToast(monitor.isHistoryPaused ? L10n.tr("Chart paused") : L10n.tr("Chart resumed"))
                    } label: {
                        Label(monitor.isHistoryPaused ? L10n.tr("Resume") : L10n.tr("Pause"), systemImage: monitor.isHistoryPaused ? "play.fill" : "pause.fill")
                    }

                    Button {
                        if monitor.isRecordingSession {
                            monitor.stopRecordingSession()
                        } else {
                            monitor.startRecordingSession()
                        }
                    } label: {
                        Label(
                            monitor.isRecordingSession ? L10n.tr("Stop (%d)", monitor.recordedPoints.count) : L10n.tr("Record"),
                            systemImage: monitor.isRecordingSession ? "stop.circle.fill" : "record.circle"
                        )
                        .foregroundStyle(monitor.isRecordingSession ? .red : .primary)
                    }

                    Button {
                        AlertAndLaunchManager.shared.saveTextFile(
                            defaultFilename: "voltscope-telemetry.csv",
                            content: monitor.recordedPoints.isEmpty ? monitor.exportHistoryCSV() : monitor.exportRecordedSessionCSV()
                        )
                        monitor.showToast(L10n.tr("Exported telemetry CSV"))
                    } label: {
                        Label(L10n.tr("Export CSV"), systemImage: "square.and.arrow.up")
                    }
                    .disabled(monitor.history.isEmpty && monitor.recordedPoints.isEmpty)

                    Button {
                        AlertAndLaunchManager.shared.saveTextFile(
                            defaultFilename: "voltscope-bench-report.md",
                            content: monitor.exportRecordedBenchReportMarkdown()
                        )
                        monitor.showToast(L10n.tr("Exported bench report"))
                    } label: {
                        Label(L10n.tr("Bench Report"), systemImage: "doc.text")
                    }
                    .disabled(monitor.history.isEmpty && monitor.recordedPoints.isEmpty)

                    Button {
                        monitor.clearHistory()
                        monitor.showToast(L10n.tr("Cleared chart history"))
                    } label: {
                        Label(L10n.tr("Clear"), systemImage: "trash")
                    }
                }
                .controlSize(.small)

                // 0.5 Live Electrical Health, Efficiency & Hardware Throttle Strip
                let snap = monitor.snapshot
                let hwReasons = USBPDDecoder.decodeChargingReasonDetails(
                    slowReason: snap.chargerHealth.slowChargingReason,
                    inhibitReason: snap.chargerHealth.chargerInhibitReason,
                    notChargingReason: snap.chargerHealth.notChargingReason,
                    ilimBackoff: snap.chargerHealth.hwIlimBackoffReason
                )
                InstrumentReadoutStrip {
                    MetricCell(
                        "VBUS Min–Max",
                        value: (monitor.stability.minVbusV != nil && monitor.stability.maxVbusV != nil)
                            ? String(format: "%.2f–%.2f V", monitor.stability.minVbusV!, monitor.stability.maxVbusV!)
                            : "—",
                        detail: monitor.stability.maxDeviationPct.map { String(format: "Max Δ %.1f%% · %d reneg", $0, monitor.stability.renegotiationCount) }
                            ?? "\(monitor.stability.renegotiationCount) reneg",
                        tint: (monitor.stability.maxDeviationPct ?? 0) > 5.0 ? .red : .primary,
                        helpTerm: .vbus
                    )
                    Divider()
                    let liveEff = (snap.isExternalConnected && (snap.telemetry.chargerEfficiencyPct ?? 0) > 0) ? snap.telemetry.chargerEfficiencyPct : nil
                    let liveAccumEff = (snap.isExternalConnected && (snap.telemetry.chargerAccumulatedEfficiencyPct ?? 0) > 0) ? snap.telemetry.chargerAccumulatedEfficiencyPct : nil
                    let liveStageV = (snap.isExternalConnected && (snap.telemetry.chargingVoltageMv ?? 0) > 0) ? snap.telemetry.chargingVoltageMv : nil
                    let liveStageA = (snap.isExternalConnected && (snap.telemetry.chargingCurrentMa ?? 0) > 0) ? snap.telemetry.chargingCurrentMa : nil
                    MetricCell(
                        L10n.tr("Mac Stage Eff."),
                        value: liveEff.map { String(format: "%.1f%%", $0) } ?? "—",
                        detail: liveAccumEff.map { String(format: "Accum %.1f%%", $0) }
                            ?? ((snap.isExternalConnected && (snap.telemetry.adapterEfficiencyLossMw ?? 0) > 0)
                                ? String(format: "Loss %.1f W", Double(snap.telemetry.adapterEfficiencyLossMw!) / 1000.0)
                                : (snap.isExternalConnected ? L10n.tr("Not reported") : L10n.tr("On Battery"))),
                        tint: (liveEff ?? 90) < 80 ? .orange : (liveEff != nil ? .green : .secondary),
                        helpTerm: .chargerEfficiency
                    )
                    Divider()
                    MetricCell(
                        L10n.tr("Charger Output Stage"),
                        value: liveStageV.map { String(format: "%.2f V", Double($0) / 1000.0) } ?? "—",
                        detail: liveStageA.map { L10n.tr("%.2f A to pack", Double($0) / 1000.0) }
                            ?? (snap.isExternalConnected ? L10n.tr("Not reported") : L10n.tr("On Battery"))
                    )
                    Divider()
                    MetricCell(
                        L10n.tr("Hardware Flags"),
                        value: hwReasons.isEmpty && snap.chargerHealth.resetCounter == 0 ? L10n.tr("Clean") : L10n.tr("%d Flag(s)", hwReasons.count),
                        detail: snap.chargerHealth.resetCounter > 0
                            ? "Resets: \(snap.chargerHealth.resetCounter) · ThermLim: \(snap.chargerHealth.timeChargingThermallyLimitedSec)s"
                            : (snap.chargerHealth.timeChargingThermallyLimitedSec > 0
                                ? "Prior ThermLim: \(snap.chargerHealth.timeChargingThermallyLimitedSec)s"
                                : "0 resets · 0 ILIM"),
                        tint: hwReasons.contains(where: { $0.severity == "critical" }) ? .red
                            : (hwReasons.contains(where: { $0.severity == "warning" }) || snap.chargerHealth.resetCounter > 0 ? .orange : .green)
                    )
                }

                if !hwReasons.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(hwReasons) { reason in
                            HStack(alignment: .top, spacing: 8) {
                                StatusBadge(text: reason.summary, color: severityColor(reason.severity))
                                Text(reason.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.75)
                    )
                }

                // 1. 30s Load & Voltage-Sag Stress Test + Passive Sustained Watch Panel
                InstrumentSection(
                    L10n.tr("Load & Stability Tests"),
                    trailing: monitor.isStressTesting
                        ? String(format: "%@ · %.0f%%", monitor.stressPhaseLabel.isEmpty ? L10n.tr("Running") : monitor.stressPhaseLabel, monitor.stressProgress * 100)
                        : (monitor.isSustainedWatching
                            ? L10n.tr("Sustained Watch · %.0f%%", monitor.sustainedWatchProgress * 100)
                            : nil),
                    helpTerm: .droop
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            if monitor.isStressTesting {
                                StatusBadge(text: monitor.stressPhaseLabel.isEmpty ? L10n.tr("Running") : monitor.stressPhaseLabel, color: .accentColor)
                                ProgressView(value: monitor.stressProgress)
                                    .frame(maxWidth: 180)
                                Button(L10n.tr("Cancel")) {
                                    monitor.cancelStressTest()
                                    monitor.showToast(L10n.tr("Stress test cancelled"))
                                }
                                .controlSize(.small)
                            } else {
                                Button(L10n.tr("Run 30s Stress Test (⌘T)")) {
                                    monitor.startStressTest(durationSeconds: 30)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(!monitor.snapshot.isExternalConnected)
                            }

                            Divider().frame(height: 18)

                            if monitor.isSustainedWatching {
                                StatusBadge(
                                    text: L10n.tr("Watching %dm (%.0f%%)", monitor.sustainedWatchTargetMinutes, monitor.sustainedWatchProgress * 100),
                                    color: .green
                                )
                                Button(L10n.tr("Stop Watch")) {
                                    monitor.cancelSustainedWatch()
                                }
                                .controlSize(.small)
                            } else {
                                Button(L10n.tr("5m Sustained Watch")) {
                                    monitor.startSustainedWatch(durationMinutes: 5)
                                }
                                .controlSize(.small)
                                .disabled(!monitor.snapshot.isExternalConnected)

                                Button(L10n.tr("15m Watch")) {
                                    monitor.startSustainedWatch(durationMinutes: 15)
                                }
                                .controlSize(.small)
                                .disabled(!monitor.snapshot.isExternalConnected)
                            }
                            Spacer()
                        }

                        Text(
                            monitor.snapshot.isExternalConnected
                                ? L10n.tr("30s Stress Test applies a safe P-core load (auto-aborts ≥43°C) to measure OLS VBUS droop & cable+source R_eff (mΩ). Sustained Watch passively tracks wattage drops, VBUS drift, and resets over 5–15 min to catch charger-brick thermal throttling.")
                                : L10n.tr("Connect an external charger to run the voltage-sag stress test or sustained thermal watch.")
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        if monitor.snapshot.isExternalConnected && monitor.snapshot.battery.socMacOS >= 80 && !monitor.isStressTesting {
                            HStack(spacing: 6) {
                                Image(systemName: "info.circle")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                Text("Battery is at \(monitor.snapshot.battery.socMacOS)% SoC (CV taper). For highest R_eff accuracy, run the 30s Stress Test below 75% SoC where charge current swing (ΔI) is wider.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if let verdict = monitor.lastStressVerdict {
                            Divider()
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    StatusBadge(text: verdict.passed ? "PASS" : "WARN", color: verdict.passed ? .green : .orange)
                                    StatusBadge(
                                        text: "\(verdict.confidence) Confidence",
                                        color: verdict.confidence == "High" ? .green : (verdict.confidence == "Medium" ? .accentColor : .orange)
                                    )
                                    if verdict.hasCableDropCompensation {
                                        StatusBadge(text: "Cable-Drop Comp", color: .green)
                                        HelpPopoverButton(term: .cableDropComp)
                                    }
                                    if let r2 = verdict.rSquared, !verdict.hasCableDropCompensation {
                                        Text(String(format: "R² %.2f", r2))
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(String(format: "Idle %.2f V → Min %.2f V · Peak %.1f W", verdict.idleVbusV, verdict.minLoadedVbusV, verdict.peakWatts))
                                        .font(.system(.caption, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                Text(verdict.summary)
                                    .font(.system(.caption, design: .monospaced))
                                    .monospacedDigit()
                                if let tip = verdict.coachingTip {
                                    Text("Tip: \(tip)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        if let sw = monitor.lastSustainedVerdict {
                            Divider()
                            HStack(spacing: 8) {
                                StatusBadge(text: sw.passed ? "SUSTAINED PASS" : "SUSTAINED WARN", color: sw.passed ? .green : .orange)
                                Text(sw.summary)
                                    .font(.system(.caption, design: .monospaced))
                                    .monospacedDigit()
                                Spacer()
                            }
                        }
                    }
                }

                // 2. Chart 1: Power Flow (W) with Hover Crosshair
                InstrumentSection(
                    "Live Power Flow (Watts)",
                    trailing: hoveredPoint.map { hp in
                        String(
                            format: "%@ · In %.1f W · Sys %.1f W · Bat %+.1f W",
                            hp.timestamp.formatted(date: .omitted, time: .standard),
                            hp.inputWatts, hp.systemWatts, hp.batteryWatts
                        )
                    } ?? String(
                        format: "In %.1f W · Sys %.1f W · Bat %+.1f W (%d pts)",
                        monitor.snapshot.liveInputWatts,
                        monitor.snapshot.liveSystemLoadWatts,
                        monitor.snapshot.liveBatteryWatts,
                        visibleHistory.count
                    )
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 14) {
                            chartLegend(color: .accentColor, label: "DC-In (W)")
                            chartLegend(color: .orange, label: "System Load (W)")
                            chartLegend(color: .green, label: "Battery Flow (W)")
                            Spacer()
                            Toggle("Thermal & Fan", isOn: $showThermalFanStrip)
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .font(.caption2)
                            Text("Hover to inspect")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Chart(visibleHistory) { pt in
                            AreaMark(
                                x: .value("Time", pt.timestamp),
                                y: .value("Watts", pt.inputWatts)
                            )
                            .foregroundStyle(Color.accentColor.opacity(0.08))

                            LineMark(
                                x: .value("Time", pt.timestamp),
                                y: .value("Watts", pt.inputWatts),
                                series: .value("Channel", "DC-In")
                            )
                            .foregroundStyle(Color.accentColor)
                            .lineStyle(StrokeStyle(lineWidth: 1.6))

                            LineMark(
                                x: .value("Time", pt.timestamp),
                                y: .value("Watts", pt.systemWatts),
                                series: .value("Channel", "System")
                            )
                            .foregroundStyle(Color.orange)
                            .lineStyle(StrokeStyle(lineWidth: 1.6))

                            LineMark(
                                x: .value("Time", pt.timestamp),
                                y: .value("Watts", pt.batteryWatts),
                                series: .value("Channel", "Battery")
                            )
                            .foregroundStyle(Color.green)
                            .lineStyle(StrokeStyle(lineWidth: 1.6))

                            if let hp = hoveredPoint {
                                RuleMark(x: .value("Selected", hp.timestamp))
                                    .foregroundStyle(Color.secondary.opacity(0.4))
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            }
                        }
                        .chartXSelection(value: $selectedTimestamp)
                        .chartYAxis {
                            AxisMarks(position: .trailing) { val in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                    .foregroundStyle(Color(nsColor: .separatorColor))
                                AxisValueLabel {
                                    if let d = val.as(Double.self) {
                                        Text(String(format: "%.0f W", d))
                                            .font(.system(.caption2, design: .monospaced))
                                            .monospacedDigit()
                                    }
                                }
                            }
                        }
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                    .foregroundStyle(Color(nsColor: .separatorColor).opacity(0.6))
                                AxisValueLabel(format: .dateTime.hour().minute().second())
                                    .font(.system(.caption2, design: .monospaced))
                            }
                        }
                        .frame(height: 195)

                        if showThermalFanStrip {
                            Divider()
                            HStack(spacing: 14) {
                                chartLegend(color: .red, label: "Battery Temp (°C)")
                                chartLegend(color: .teal, label: "Max Fan (kRPM ×10)")
                                Spacer()
                                if let hp = hoveredPoint {
                                    Text(String(format: "%.1f °C · %.0f RPM", hp.batteryTempC, hp.maxFanRPM))
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(String(format: "%.1f °C · %.0f RPM",
                                                monitor.batteryHealth.peakBatteryTempC ?? monitor.snapshot.battery.temperatureC ?? 0,
                                                monitor.extended.fans.map(\.currentRPM).max() ?? 0))
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Chart(visibleHistory) { pt in
                                LineMark(
                                    x: .value("Time", pt.timestamp),
                                    y: .value("Value", pt.batteryTempC),
                                    series: .value("Thermal", "Temp °C")
                                )
                                .foregroundStyle(Color.red)
                                .lineStyle(StrokeStyle(lineWidth: 1.4))

                                LineMark(
                                    x: .value("Time", pt.timestamp),
                                    y: .value("Value", pt.maxFanRPM / 100.0),
                                    series: .value("Thermal", "Fan")
                                )
                                .foregroundStyle(Color.teal)
                                .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [4, 2]))

                                if let hp = hoveredPoint {
                                    RuleMark(x: .value("Selected", hp.timestamp))
                                        .foregroundStyle(Color.secondary.opacity(0.4))
                                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                }
                            }
                            .chartXSelection(value: $selectedTimestamp)
                            .chartYAxis {
                                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { val in
                                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                        .foregroundStyle(Color(nsColor: .separatorColor))
                                    AxisValueLabel {
                                        if let d = val.as(Double.self) {
                                            Text(String(format: "%.0f°", d))
                                                .font(.system(.caption2, design: .monospaced))
                                        }
                                    }
                                }
                            }
                            .chartXAxis(.hidden)
                            .frame(height: 82)
                        }
                    }
                }

                // 3. Oscilloscope Chart 2: VBUS Regulation (Auto-Scaled around ±5% Tolerance Band!)
                InstrumentSection(
                    "VBUS Regulation (Volts · Auto-Zoomed ±5% USB-PD Spec Band)",
                    trailing: monitor.stability.nominalVbusV.map { nom in
                        let devStr = monitor.stability.maxDeviationPct.map { String(format: " · Max Δ %.1f%%", $0) } ?? ""
                        return String(format: "Nominal %.2f V%@", nom, devStr)
                    } ?? "No nominal",
                    helpTerm: .vbus
                ) {
                    let nominal = monitor.stability.nominalVbusV ?? 20.0
                    let lowBand = nominal * 0.95
                    let highBand = nominal * 1.05
                    let vbusPoints = visibleHistory.filter { $0.vbusVolts > 1.0 }

                    if vbusPoints.isEmpty {
                        Text("Waiting for external VBUS voltage samples…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(height: 120)
                    } else {
                        Chart {
                            if monitor.snapshot.isExternalConnected && nominal > 0 {
                                RectangleMark(
                                    yStart: .value("Low", lowBand),
                                    yEnd: .value("High", highBand)
                                )
                                .foregroundStyle(Color.green.opacity(0.09))

                                RuleMark(y: .value("Nominal", nominal))
                                    .foregroundStyle(Color.secondary.opacity(0.5))
                                    .lineStyle(StrokeStyle(lineWidth: 0.75, dash: [4, 4]))
                            }

                            ForEach(vbusPoints) { pt in
                                LineMark(
                                    x: .value("Time", pt.timestamp),
                                    y: .value("VBUS", pt.vbusVolts)
                                )
                                .foregroundStyle(Color.accentColor)
                                .lineStyle(StrokeStyle(lineWidth: 1.75))
                            }
                        }
                        .chartYScale(domain: vbusDomain)
                        .chartYAxis {
                            AxisMarks(position: .trailing) { val in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                    .foregroundStyle(Color(nsColor: .separatorColor))
                                AxisValueLabel {
                                    if let d = val.as(Double.self) {
                                        Text(String(format: "%.2f V", d))
                                            .font(.system(.caption2, design: .monospaced))
                                            .monospacedDigit()
                                    }
                                }
                            }
                        }
                        .frame(height: 170)
                    }
                }

                // 4. Oscilloscope Chart 3: Current & Auto-Scaled Battery Temperature
                HStack(spacing: 12) {
                    InstrumentSection(
                        "IBUS Current (Amps)",
                        trailing: monitor.snapshot.liveIbusAmps.map { String(format: "%.2f A live", $0) } ?? "0.00 A"
                    ) {
                        Chart(visibleHistory) { pt in
                            LineMark(x: .value("Time", pt.timestamp), y: .value("Amps", pt.ibusAmps))
                                .foregroundStyle(Color.green)
                                .lineStyle(StrokeStyle(lineWidth: 1.6))
                        }
                        .chartYAxis {
                            AxisMarks(position: .trailing) { val in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                    .foregroundStyle(Color(nsColor: .separatorColor))
                                AxisValueLabel {
                                    if let d = val.as(Double.self) {
                                        Text(String(format: "%.2f A", d))
                                            .font(.system(.caption2, design: .monospaced))
                                            .monospacedDigit()
                                    }
                                }
                            }
                        }
                        .frame(height: 145)
                    }

                    InstrumentSection(
                        "Battery Temperature (°C)",
                        trailing: monitor.batteryHealth.peakBatteryTempC.map { String(format: "%.1f °C peak", $0) } ?? "—"
                    ) {
                        let tempPoints = visibleHistory.filter { $0.batteryTempC > 5.0 }
                        Chart(tempPoints) { pt in
                            LineMark(x: .value("Time", pt.timestamp), y: .value("Temp", pt.batteryTempC))
                                .foregroundStyle(Color.orange)
                                .lineStyle(StrokeStyle(lineWidth: 1.6))
                        }
                        .chartYScale(domain: tempDomain)
                        .chartYAxis {
                            AxisMarks(position: .trailing) { val in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                    .foregroundStyle(Color(nsColor: .separatorColor))
                                AxisValueLabel {
                                    if let d = val.as(Double.self) {
                                        Text(String(format: "%.1f°", d))
                                            .font(.system(.caption2, design: .monospaced))
                                            .monospacedDigit()
                                    }
                                }
                            }
                        }
                        .frame(height: 145)
                    }
                }

                // 5. Live Cooling Fans & Subsystem Power Strip
                if !monitor.extended.fans.isEmpty {
                    InstrumentSection("Cooling Fans & Power Rails", helpTerm: .thermalPressure) {
                        HStack(spacing: 16) {
                            ForEach(monitor.extended.fans) { fan in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(fan.name).font(.caption.weight(.semibold))
                                        Spacer()
                                        Text(String(format: "%.0f / %.0f RPM", fan.currentRPM, fan.maxRPM))
                                            .font(.system(.caption, design: .monospaced))
                                            .monospacedDigit()
                                    }
                                    ProgressView(value: fan.loadPercent, total: 100)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            if let railW = monitor.extended.smcBatteryRailWatts {
                                Divider().frame(height: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("SMC Battery Rail (PPBR)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(String(format: "%.2f W", railW))
                                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                }
                // 5.5 Cumulative macOS Power Telemetry Counters (Since Boot)
                let t = monitor.snapshot.telemetry
                if t.accumulatedWallEnergyRaw != nil || t.accumulatedSystemEnergyRaw != nil || t.accumulatedAdapterLossRaw != nil || t.powerTelemetryErrorCount != nil {
                    InstrumentSection("Cumulative Energy Counters (Since Boot)") {
                        InstrumentReadoutStrip {
                            MetricCell(
                                "Accum. Wall Energy",
                                value: t.accumulatedWallEnergyRaw.map { formatAccumulatedEnergy($0) } ?? "—",
                                detail: "WallEnergyEstimate"
                            )
                            Divider()
                            MetricCell(
                                "Accum. System Energy",
                                value: t.accumulatedSystemEnergyRaw.map { formatAccumulatedEnergy($0) } ?? "—",
                                detail: "SystemEnergyConsumed"
                            )
                            Divider()
                            MetricCell(
                                "Accum. Adapter Loss",
                                value: t.accumulatedAdapterLossRaw.map { formatAccumulatedEnergy($0) } ?? "—",
                                detail: "AdapterEfficiencyLoss"
                            )
                            Divider()
                            MetricCell(
                                "Telemetry Errors",
                                value: "\(t.powerTelemetryErrorCount ?? 0)",
                                detail: "PowerTelemetryErrorCount",
                                tint: (t.powerTelemetryErrorCount ?? 0) > 0 ? .orange : .green
                            )
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private func formatAccumulatedEnergy(_ raw: Int64) -> String {
        let absVal = Double(abs(raw))
        if absVal >= 1_000_000_000 {
            return String(format: "%.2fB", absVal / 1_000_000_000.0)
        }
        if absVal >= 1_000_000 {
            return String(format: "%.1fM", absVal / 1_000_000.0)
        }
        if absVal >= 1_000 {
            return String(format: "%.1fK", absVal / 1_000.0)
        }
        return "\(raw)"
    }

    private func chartLegend(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color)
                .frame(width: 10, height: 3)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
