import ChargerCore
import Charts
import SwiftUI

struct BatteryDeepHealthView: View {
    let monitor: PowerTelemetryMonitor

    private static let dayFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt
    }()

    var body: some View {
        let b = monitor.snapshot.battery
        let smc = monitor.snapshot.smcSensors
        let assess = monitor.batteryHealth

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Top Battery Readout Strip
                InstrumentReadoutStrip {
                    MetricCell(
                        L10n.tr("SoC (macOS / HW)"),
                        value: "\(b.socMacOS)%",
                        detail: b.socHardware.map { L10n.tr("Hardware %d%%", $0) } ?? "HW N/A"
                    )
                    Divider()
                    MetricCell(
                        L10n.tr("Pack Health"),
                        value: String(format: "%.1f%%", b.healthPercent),
                        detail: assess.conditionLabel,
                        tint: b.healthPercent >= 80 ? .green : .orange,
                        helpTerm: .qmax
                    )
                    Divider()
                    MetricCell(
                        L10n.tr("Cycle Count"),
                        value: "\(b.cycleCount)",
                        detail: b.designCycleCount.map { L10n.tr("Design %d", $0) } ?? "—"
                    )
                    Divider()
                    MetricCell(
                        L10n.tr("Cell Imbalance Δ"),
                        value: b.cellImbalanceMv.map { "\($0) mV" } ?? "—",
                        detail: assess.imbalanceStatus,
                        tint: (b.cellImbalanceMv ?? 0) > 40 ? .orange : .green,
                        helpTerm: .cellImbalance
                    )
                    Divider()
                    MetricCell(
                        L10n.tr("Peak Temp"),
                        value: assess.peakBatteryTempC.map { String(format: "%.1f °C", $0) } ?? "—",
                        detail: smc.available ? L10n.tr("SMC TB0T–2T active") : L10n.tr("Pack sensor"),
                        tint: (assess.peakBatteryTempC ?? 0) >= 40 ? .orange : .primary
                    )
                }

                // 2. Pack Identity, Capacity & 3-Sensor SMC Temps
                HStack(alignment: .top, spacing: 12) {
                    InstrumentSection(L10n.tr("Gas Gauge & Cell Chemistry")) {
                        VStack(spacing: 6) {
                            KeyValueRow(L10n.tr("Cell Vendor"), b.cellVendor ?? L10n.tr("Not reported"))
                            KeyValueRow(L10n.tr("Gas Gauge IC"), b.deviceName ?? L10n.tr("Not reported"))
                            KeyValueRow(L10n.tr("ChemID / FW"), "\(b.chemID.map { String(format: "0x%X", $0) } ?? "—") · \(b.gasGaugeFirmwareVersion.map { String(format: "0x%X", $0) } ?? "—")")
                            KeyValueRow(L10n.tr("Manufacture Date"), b.manufactureDate ?? L10n.tr("Not reported"))
                            if let firstUse = b.dateOfFirstUse {
                                KeyValueRow(L10n.tr("Date of First Use"), firstUse)
                            }
                            KeyValueRow(L10n.tr("Capacity (Max / Design)"), "\(b.nominalChargeCapacityMah ?? b.rawMaxCapacityMah) / \(b.designCapacityMah) mAh")
                            if b.trueRemainingCapacityMah != nil || b.absoluteCapacityMah != nil {
                                KeyValueRow(
                                    L10n.tr("True Rem. / Absolute Cap"),
                                    "\(b.trueRemainingCapacityMah.map { "\($0) mAh" } ?? "—") · \(b.absoluteCapacityMah.map { "\($0) mAh" } ?? "—")"
                                )
                            }
                            KeyValueRow(
                                L10n.tr("Pack Voltage / Current"),
                                "\(b.voltageMv.map { String(format: "%.3f V", Double($0) / 1000.0) } ?? "—") · \((b.instantAmperageMa ?? b.amperageMa).map { "\($0) mA" } ?? "—")"
                            )
                            if let bootMv = b.bootVoltageMv, bootMv > 0 {
                                KeyValueRow(L10n.tr("Boot Voltage"), String(format: "%.3f V", Double(bootMv) / 1000.0))
                            }
                            if let emptyMin = b.avgTimeToEmptyMin {
                                KeyValueRow(L10n.tr("Gas-Gauge Time to Empty"), emptyMin < 60 ? L10n.tr("%d min", emptyMin) : "\(emptyMin / 60)h \(emptyMin % 60)m")
                            }
                            if let hw = b.socHardware, abs(hw - b.socMacOS) >= 4 {
                                KeyValueRow(L10n.tr("Fuel-Gauge Drift"), "macOS \(b.socMacOS)% vs HW \(hw)% (Δ\(abs(hw - b.socMacOS))%)", tint: .orange, helpTerm: .calibration)
                            }
                        }
                    }

                    InstrumentSection(L10n.tr("Battery Temperature & Voltage Sensors")) {
                        VStack(spacing: 6) {
                            KeyValueRow(L10n.tr("TB0T (Sensor 0)"), smc.batteryTemp0C.map { String(format: "%.2f °C", $0) } ?? L10n.tr("Not reported"))
                            KeyValueRow(L10n.tr("TB1T (Sensor 1)"), smc.batteryTemp1C.map { String(format: "%.2f °C", $0) } ?? L10n.tr("Not reported"))
                            KeyValueRow(L10n.tr("TB2T (Sensor 2)"), smc.batteryTemp2C.map { String(format: "%.2f °C", $0) } ?? L10n.tr("Not reported"))
                            Divider()
                            KeyValueRow("BC1V / BC2V / BC3V", formatSMCBanks(smc))
                            KeyValueRow(L10n.tr("Pack Virtual Temp"), b.virtualTemperatureC.map { String(format: "%.1f °C", $0) } ?? L10n.tr("Not reported"))
                            KeyValueRow(L10n.tr("Daily SoC Range"), (b.dailyMinSoc != nil && b.dailyMaxSoc != nil) ? "\(b.dailyMinSoc!)% – \(b.dailyMaxSoc!)%" : L10n.tr("Not reported"))
                        }
                    }
                }

                // 3. Connected Bluetooth / HID Accessory Batteries
                if !monitor.extended.accessoryBatteries.isEmpty {
                    InstrumentSection("Connected Wireless / HID Accessory Batteries", trailing: "\(monitor.extended.accessoryBatteries.count) devices") {
                        HStack(spacing: 12) {
                            ForEach(monitor.extended.accessoryBatteries) { acc in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(acc.name).font(.caption.weight(.medium))
                                    HStack {
                                        Text("\(acc.batteryPercent)%")
                                            .font(.system(.callout, design: .monospaced).weight(.semibold))
                                            .foregroundStyle(acc.batteryPercent <= 20 ? .orange : .green)
                                        Text(acc.transport).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(8)
                                .background(Color(nsColor: .windowBackgroundColor))
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
                            }
                            Spacer()
                        }
                    }
                }

                // 4. 3-Bank Cell Telemetry Table
                InstrumentSection(L10n.tr("Battery Cell Banks"), trailing: L10n.tr("%d banks", b.banks.count), helpTerm: .weightedRa) {
                    if b.banks.isEmpty {
                        Text(L10n.tr("Per-bank cell telemetry is not reported by this Mac."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Table(b.banks) {
                            TableColumn(L10n.tr("Bank")) { bank in
                                Text(L10n.tr("Bank %d", bank.bankIndex)).font(.system(.body, design: .monospaced).weight(.semibold))
                            }
                            .width(75)
                            TableColumn(L10n.tr("Cell Voltage")) { bank in
                                Text(bank.cellVoltageMv.map { "\($0) mV" } ?? "—")
                                    .font(.system(.body, design: .monospaced))
                                    .monospacedDigit()
                            }
                            TableColumn("Qmax") { bank in
                                Text(bank.qmaxMah.map { "\($0) mAh" } ?? "—")
                                    .font(.system(.body, design: .monospaced))
                                    .monospacedDigit()
                            }
                            TableColumn(L10n.tr("Weighted Ra")) { bank in
                                Text(bank.weightedRaMOhm.map { "\($0) mΩ" } ?? "—")
                                    .font(.system(.body, design: .monospaced))
                                    .monospacedDigit()
                            }
                            TableColumn(L10n.tr("Chem Weighted Ra")) { bank in
                                Text(bank.chemicalWeightedRaMOhm.map { "\($0) mΩ" } ?? "—")
                                    .font(.system(.body, design: .monospaced))
                                    .monospacedDigit()
                            }
                            TableColumn(L10n.tr("Time @ High SoC")) { bank in
                                Text(bank.timeAtHighSocSec.map { String(format: "%.1f hrs", Double($0) / 3600.0) } ?? "—")
                                    .font(.system(.caption, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            TableColumn(L10n.tr("Ra Points")) { bank in
                                Text("\(bank.raTableMOhm.count) pts")
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tableStyle(.inset(alternatesRowBackgrounds: true))
                        .frame(minHeight: 120)
                    }
                }

                // 5. 15-Point Ra00–Ra14 Impedance Curve Chart
                let hasRa = b.banks.contains { !$0.raTableMOhm.isEmpty }
                InstrumentSection(L10n.tr("15-Point Internal Impedance Curve (Ra00–Ra14, mΩ)"), helpTerm: .raTable) {
                    if !hasRa {
                        Text(L10n.tr("Ra00–Ra14 impedance curves are not reported by this Mac."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Chart {
                            ForEach(b.banks) { bank in
                                ForEach(Array(bank.raTableMOhm.enumerated()), id: \.offset) { idx, ra in
                                    LineMark(
                                        x: .value("Point", idx),
                                        y: .value("mΩ", ra),
                                        series: .value("Bank", "Bank \(bank.bankIndex)")
                                    )
                                    .foregroundStyle(by: .value("Bank", "Bank \(bank.bankIndex)"))
                                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                                }
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .trailing) { val in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                    .foregroundStyle(Color(nsColor: .separatorColor))
                                AxisValueLabel {
                                    if let d = val.as(Int.self) {
                                        Text("\(d) mΩ").font(.system(.caption2, design: .monospaced)).monospacedDigit()
                                    }
                                }
                            }
                        }
                        .frame(height: 165)
                    }
                }

                // 6. Sleep Drain & Wake-History Analyzer + Long-Term Health Trend
                HStack(alignment: .top, spacing: 12) {
                    InstrumentSection(
                        L10n.tr("Sleep Drain & Wake History (24h)"),
                        trailing: L10n.tr("%d sleep interval(s)", monitor.extended.sleepDrainEvents.count),
                        helpTerm: .darkWake
                    ) {
                        if monitor.extended.sleepDrainEvents.isEmpty {
                            Text(L10n.tr("No 5+ minute sleep intervals found in the last 24h pmset log."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            let audit = SleepDrainAuditSummary.summarize(
                                monitor.extended.sleepDrainEvents,
                                fullPackWh: b.fullPackWh
                            )
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 12) {
                                    Text(String(format: "Total: -%d%% (%.1f Wh)", audit.totalDrainPercent, audit.totalDrainWh))
                                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                                        .foregroundStyle(audit.averageDrainPerHour > 1.5 ? .orange : .green)
                                    Text(String(format: "Avg %.2f%%/h", audit.averageDrainPerHour))
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    Text("\(audit.totalDarkWakes) DarkWakes")
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(audit.totalDarkWakes > 4 ? .orange : .secondary)
                                    Spacer()
                                }
                                if !audit.topWakeCulprits.isEmpty {
                                    HStack(spacing: 6) {
                                        Text("Top wakes:")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        ForEach(audit.topWakeCulprits.prefix(3)) { c in
                                            StatusBadge(text: "\(c.reason) ×\(c.count)", color: .orange)
                                        }
                                        Spacer()
                                    }
                                }
                                Table(monitor.extended.sleepDrainEvents) {
                                    TableColumn("Sleep → Wake") { ev in
                                        Text("\(ev.sleepStart.formatted(date: .omitted, time: .shortened))–\(ev.wakeEnd.formatted(date: .omitted, time: .shortened))")
                                            .font(.system(.caption, design: .monospaced))
                                    }
                                    TableColumn("Drop") { ev in
                                        Text(String(format: "-%d%% · %.1f Wh (%.1f%%/h)", ev.drainPercent, ev.drainWh(fullPackWh: b.fullPackWh), ev.drainPerHour))
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(ev.drainPerHour > 1.5 ? .orange : .green)
                                    }
                                    TableColumn("DarkWakes") { ev in
                                        Text("\(ev.darkWakeCount)")
                                            .font(.system(.caption, design: .monospaced))
                                    }
                                    .width(68)
                                    TableColumn("Wake Reason", value: \.wakeReason)
                                }
                                .tableStyle(.inset(alternatesRowBackgrounds: true))
                                .frame(minHeight: 130)
                            }
                        }
                    }

                    InstrumentSection(
                        L10n.tr("Long-Term Battery Health Log"),
                        trailing: monitor.estimatedCyclesTo80.map { L10n.tr("~%d cycles to 80%%", $0) } ?? L10n.tr("%d daily log(s)", monitor.batteryHistory.count)
                    ) {
                        let datedHistory: [(date: Date, entry: BatteryHealthHistoryEntry)] = monitor.batteryHistory.compactMap { entry in
                            guard let d = Self.dayFormatter.date(from: entry.dateString) else { return nil }
                            return (d, entry)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            if datedHistory.count >= 2 {
                                Chart(datedHistory, id: \.entry.id) { pt in
                                    LineMark(x: .value("Date", pt.date), y: .value("Health %", pt.entry.healthPercent))
                                        .foregroundStyle(Color.green)
                                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                                }
                                .chartXAxis {
                                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                                            .foregroundStyle(Color(nsColor: .separatorColor).opacity(0.6))
                                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                                            .font(.system(.caption2, design: .monospaced))
                                    }
                                }
                                .frame(height: 110)
                            } else if let latest = monitor.batteryHistory.first {
                                KeyValueRow("Baseline Logged (\(latest.dateString))", String(format: "%.1f%% · %d mAh · %d cycles", latest.healthPercent, latest.maxCapacityMah, latest.cycleCount))
                                Text("VoltScope logs one daily snapshot automatically to chart long-term capacity wear over months.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let fc = monitor.batteryForecast {
                                HStack(spacing: 12) {
                                    Text(String(format: "Wear: %.2f%%/100 cycles", fc.wearPercentPer100Cycles))
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                    if let d = fc.projected80Date {
                                        Text("Est. 80% date: \(d.formatted(.dateTime.month(.abbreviated).year()))")
                                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                                            .foregroundStyle(.green)
                                    }
                                    Spacer()
                                }
                            }
                            if !monitor.batteryHistory.isEmpty {
                                HStack {
                                    Spacer()
                                    Button("Export Health CSV…") {
                                        AlertAndLaunchManager.shared.saveTextFile(
                                            defaultFilename: "voltscope-battery-history.csv",
                                            content: monitor.exportBatteryHistoryCSV()
                                        )
                                        monitor.showToast("Exported battery health CSV")
                                    }
                                    .controlSize(.mini)
                                }
                            }
                            Divider()
                            // Guided Battery Calibration Assistant
                            HStack {
                                ExplainedLabel(L10n.tr("Battery Calibration Assistant"), term: .calibration, font: .caption.weight(.semibold))
                                Spacer()
                                if monitor.calibrationStep == 0 {
                                    Button(L10n.tr("Start Guide")) { monitor.calibrationStep = 1 }
                                        .controlSize(.small)
                                } else {
                                    Button(L10n.tr("Reset")) { monitor.calibrationStep = 0 }
                                        .controlSize(.small)
                                }
                            }
                            if monitor.calibrationStep > 0 {
                                calibrationChecklist
                            }
                        }
                    }
                }

                // 7. Lifetime Extremes & Safety Flags
                HStack(alignment: .top, spacing: 12) {
                    InstrumentSection(L10n.tr("Lifetime Extremes")) {
                        if let lt = b.lifetime {
                            VStack(spacing: 6) {
                                KeyValueRow(L10n.tr("Total Operating Time"), lt.totalOperatingTimeMin.map { "\($0 / 60) hrs" } ?? "—")
                                KeyValueRow(
                                    L10n.tr("Temp Min / Avg / Max"),
                                    "\(lt.minTempC.map { String(format: "%.1f", $0) } ?? "—") / \(lt.avgTempC.map { String(format: "%.1f", $0) } ?? "—") / \(lt.maxTempC.map { String(format: "%.1f", $0) } ?? "—") °C"
                                )
                                KeyValueRow(
                                    L10n.tr("Peak Charge / Discharge"),
                                    "\(lt.maxChargeCurrentMa.map { "\($0) mA" } ?? "—") / \(lt.maxDischargeCurrentMa.map { "\($0) mA" } ?? "—")"
                                )
                                KeyValueRow(
                                    L10n.tr("Pack Voltage Min / Max"),
                                    "\(lt.minPackVoltageMv.map { "\($0) mV" } ?? "—") / \(lt.maxPackVoltageMv.map { "\($0) mV" } ?? "—")"
                                )
                            }
                        } else {
                            Text(L10n.tr("LifetimeData not reported by this Mac."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    InstrumentSection(L10n.tr("Safety Flags & Recommendations")) {
                        let pf = b.permanentFailureStatus ?? 0
                        let dc = b.cellDisconnectCount ?? 0
                        let upo = b.shutdownReason ?? 0
                        VStack(alignment: .leading, spacing: 6) {
                            KeyValueRow(
                                L10n.tr("Permanent Failure Status"),
                                pf == 0 ? L10n.tr("OK (0 — No Lock)") : "FAULT (0x\(String(pf, radix: 16, uppercase: true)))",
                                tint: pf == 0 ? .green : .red,
                                helpTerm: .permanentFailure
                            )
                            KeyValueRow(
                                L10n.tr("Cell Disconnect Count"),
                                dc == 0 ? "OK (0)" : L10n.tr("%d event(s)", dc),
                                tint: dc == 0 ? .green : .orange,
                                helpTerm: .cellDisconnect
                            )
                            KeyValueRow(
                                L10n.tr("Shutdown Reason (UPO)"),
                                upo == 0 ? L10n.tr("Clean (0)") : L10n.tr("Code %d", upo),
                                tint: upo == 0 ? .green : .orange,
                                helpTerm: .upoShutdown
                            )
                            let statusFlags: String = [
                                b.fullyCharged == true ? "Fully Charged" : nil,
                                b.externalChargeCapable == true ? "Ext. Charge Capable" : nil,
                                b.atCriticalLevel == true ? "CRITICAL LEVEL" : nil,
                                b.hasDeadBatteryBootData == true ? "Dead-Batt Boot Logged" : nil
                            ].compactMap { $0 }.joined(separator: " · ")
                            if !statusFlags.isEmpty {
                                KeyValueRow(
                                    "Pack Status Flags",
                                    statusFlags,
                                    tint: b.atCriticalLevel == true ? .red : .secondary
                                )
                            }
                            Divider()
                            ForEach(assess.recommendations, id: \.self) { rec in
                                Text("• \(rec)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private var calibrationChecklist: some View {
        let steps = [
            (1, "Charge to 100% and keep plugged in for 1 hour to balance all 3 cell banks."),
            (2, "Unplug and discharge normally down to ~15% SoC."),
            (3, "Plug back in and charge uninterrupted to 100%."),
            (4, "Calibration complete — re-check macOS vs Hardware SoC and Cell ΔmV.")
        ]
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(steps, id: \.0) { idx, label in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: monitor.calibrationStep > idx ? "checkmark.circle.fill" : (monitor.calibrationStep == idx ? "circle.inset.filled" : "circle"))
                        .foregroundStyle(monitor.calibrationStep >= idx ? Color.accentColor : .secondary)
                        .font(.caption)
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(monitor.calibrationStep == idx ? .primary : .secondary)
                }
            }
            HStack(spacing: 8) {
                Button("Back") {
                    monitor.calibrationStep = max(1, monitor.calibrationStep - 1)
                }
                .disabled(monitor.calibrationStep <= 1)
                Button(monitor.calibrationStep >= 4 ? "Done" : "Mark Step Complete") {
                    if monitor.calibrationStep >= 4 {
                        monitor.calibrationStep = 0
                    } else {
                        monitor.calibrationStep += 1
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.mini)
            .padding(.top, 2)
        }
    }

    private func formatSMCBanks(_ smc: SMCSensorSnapshot) -> String {
        let vals = [smc.bank1Volts, smc.bank2Volts, smc.bank3Volts].map { v in
            v.map { String(format: "%.3fV", $0) } ?? "—"
        }
        return vals.joined(separator: " / ")
    }
}
