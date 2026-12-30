import ChargerCore
import SwiftUI

struct ChargerLibraryCompareView: View {
    let monitor: PowerTelemetryMonitor
    @State private var subTab: Int = 0
    @State private var searchText: String = ""
    @State private var selectedProfileIDs: Set<String> = []
    @State private var selectedSessionIDs: Set<UUID> = []
    @State private var renamingProfile: SavedChargerProfile?
    @State private var renameText: String = ""

    private var filteredProfiles: [SavedChargerProfile] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return monitor.savedProfiles }
        return monitor.savedProfiles.filter {
            $0.customName.localizedCaseInsensitiveContains(q)
                || $0.detectedName.localizedCaseInsensitiveContains(q)
                || ($0.manufacturer ?? "").localizedCaseInsensitiveContains(q)
                || "\($0.watts)W".localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Picker(L10n.tr("Library Section"), selection: $subTab) {
                    Text(L10n.tr("Saved Chargers (%d)", monitor.savedProfiles.count)).tag(0)
                    Text(L10n.tr("Side-by-Side Compare")).tag(1)
                    Text(L10n.tr("Session Benchmarks (%d)", monitor.savedSessions.count)).tag(2)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 500)

                Spacer()

                if subTab == 0 {
                    TextField(L10n.tr("Search chargers…"), text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 190)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            if subTab == 0 {
                savedChargersTab
            } else if subTab == 1 {
                compareTab
            } else {
                sessionsTab
            }
        }
        .sheet(item: $renamingProfile) { profile in
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.tr("Rename Charger Profile"))
                    .font(.headline)
                TextField(L10n.tr("Charger label"), text: $renameText)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button(L10n.tr("Cancel")) { renamingProfile = nil }
                    Button(L10n.tr("Save")) {
                        monitor.renameProfile(id: profile.id, newName: renameText)
                        monitor.showToast(L10n.tr("Renamed charger profile"))
                        renamingProfile = nil
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(18)
            .frame(width: 320)
        }
    }

    private var savedChargersTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !monitor.savedProfiles.isEmpty {
                HStack(spacing: 8) {
                    let singleSelected = selectedProfileIDs.count == 1
                        ? monitor.savedProfiles.first(where: { $0.id == selectedProfileIDs.first })
                        : nil
                    Button(L10n.tr("Rename…")) {
                        if let p = singleSelected {
                            renameText = p.customName
                            renamingProfile = p
                        }
                    }
                    .disabled(singleSelected == nil)

                    Button(L10n.tr("Compare Selected (%d)", selectedProfileIDs.count)) {
                        subTab = 1
                    }
                    .disabled(selectedProfileIDs.count < 2)

                    Button(L10n.tr("Delete Selected"), role: .destructive) {
                        for id in selectedProfileIDs {
                            monitor.deleteProfile(id: id)
                        }
                        selectedProfileIDs.removeAll()
                        monitor.showToast(L10n.tr("Deleted selected charger profile(s)"))
                    }
                    .disabled(selectedProfileIDs.isEmpty)

                    Spacer()
                    Text(L10n.tr("⌘-click rows to compare side by side"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .controlSize(.small)
            }

            if monitor.savedProfiles.isEmpty {
                ContentUnavailableView(
                    L10n.tr("No Saved Chargers Yet"),
                    systemImage: "powerplug",
                    description: Text(L10n.tr("Chargers are automatically fingerprinted and saved whenever you plug them in."))
                )
            } else {
                Table(filteredProfiles, selection: $selectedProfileIDs) {
                    TableColumn(L10n.tr("Name"), value: \.customName)
                        .width(min: 145, ideal: 200)
                    TableColumn(L10n.tr("Make / Model")) { p in
                        let parts = [p.manufacturer, p.model, p.fwVersion.map { "FW \($0)" }].compactMap { $0 }
                        Text(parts.isEmpty ? "—" : parts.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 120, ideal: 175)
                    TableColumn(L10n.tr("Power")) { p in
                        Text("\(p.watts) W").font(.system(.body, design: .monospaced)).monospacedDigit()
                    }
                    .width(70)
                    TableColumn(L10n.tr("Grade / Score")) { p in
                        Text("\(p.lastGrade.rawValue) (\(p.lastScore))")
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .monospacedDigit()
                    }
                    .width(95)
                    TableColumn(L10n.tr("PDOs / Features")) { p in
                        let feats = [p.hasEPR ? "EPR" : nil, p.hasProgrammablePDO ? "PPS/AVS" : nil].compactMap { $0 }.joined(separator: ", ")
                        Text("\(p.pdoCount) PDOs" + (feats.isEmpty ? "" : " · \(feats)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    TableColumn(L10n.tr("Stress Test")) { p in
                        if let sv = p.lastStressVerdict {
                            StatusBadge(text: sv.passed ? "PASS (\(String(format: "%.1f%%", sv.voltageDroopPercent)))" : "WARN", color: sv.passed ? .green : .orange)
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                    .width(120)
                    TableColumn(L10n.tr("Last Seen")) { p in
                        Text(p.lastSeen.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .contextMenu(forSelectionType: String.self) { ids in
                    if let id = ids.first, let profile = monitor.savedProfiles.first(where: { $0.id == id }) {
                        Button("Rename…") {
                            renameText = profile.customName
                            renamingProfile = profile
                        }
                        Button("Copy Summary") {
                            AlertAndLaunchManager.shared.copyToClipboard("\(profile.customName) — \(profile.watts)W · Grade \(profile.lastGrade.rawValue) (\(profile.lastScore)/100)")
                            monitor.showToast("Copied charger summary")
                        }
                        Divider()
                        Button("Delete", role: .destructive) {
                            monitor.deleteProfile(id: profile.id)
                            monitor.showToast("Deleted \(profile.customName)")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private var compareTab: some View {
        let compared = monitor.savedProfiles.filter { selectedProfileIDs.contains($0.id) }
        let items = compared.count >= 2 ? Array(compared.prefix(4)) : Array(monitor.savedProfiles.prefix(4))
        let bestScore = items.map(\.lastScore).max() ?? 0
        let bestWatts = items.map(\.watts).max() ?? 0

        return ScrollView {
            if items.count < 2 {
                ContentUnavailableView(
                    L10n.tr("Connect at Least 2 Chargers to Compare"),
                    systemImage: "square.split.2x1",
                    description: Text(L10n.tr("Select 2–4 rows in Saved Chargers (⌘-click) or plug in additional chargers to compare them side by side."))
                )
                .padding(.top, 40)
            } else {
                InstrumentSection(L10n.tr("Side-by-Side Comparison (%d Chargers)", items.count)) {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Text("Metric").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(items) { p in
                                Text(p.customName).font(.subheadline.weight(.semibold)).lineLimit(1)
                            }
                        }
                        Divider()
                        GridRow {
                            Text("Score / Grade").font(.caption).foregroundStyle(.secondary)
                            ForEach(items) { p in
                                Text("\(p.lastScore)/100 (\(p.lastGrade.rawValue))")
                                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(p.lastScore == bestScore ? .green : .primary)
                            }
                        }
                        GridRow {
                            Text("Make / FW").font(.caption).foregroundStyle(.secondary)
                            ForEach(items) { p in
                                let txt = [p.manufacturer, p.model, p.fwVersion.map { "FW \($0)" }].compactMap { $0 }.joined(separator: " · ")
                                Text(txt.isEmpty ? "—" : txt)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        GridRow {
                            Text("Rated Power").font(.caption).foregroundStyle(.secondary)
                            ForEach(items) { p in
                                Text("\(p.watts) W")
                                    .font(.system(.subheadline, design: .monospaced))
                                    .foregroundStyle(p.watts == bestWatts ? .green : .primary)
                            }
                        }
                        GridRow {
                            Text("PDO Count").font(.caption).foregroundStyle(.secondary)
                            ForEach(items) { p in
                                Text("\(p.pdoCount)").font(.system(.subheadline, design: .monospaced))
                            }
                        }
                        GridRow {
                            Text("PPS / AVS").font(.caption).foregroundStyle(.secondary)
                            ForEach(items) { p in
                                Text(p.hasProgrammablePDO ? "Yes" : "No").font(.subheadline)
                            }
                        }
                        GridRow {
                            Text("USB-PD EPR").font(.caption).foregroundStyle(.secondary)
                            ForEach(items) { p in
                                Text(p.hasEPR ? "Yes" : "No").font(.subheadline)
                            }
                        }
                        GridRow {
                            Text("Stress Droop %").font(.caption).foregroundStyle(.secondary)
                            ForEach(items) { p in
                                if let sv = p.lastStressVerdict {
                                    Text(String(format: "%.2f%% (%@)", sv.voltageDroopPercent, sv.passed ? "PASS" : "WARN"))
                                        .font(.system(.subheadline, design: .monospaced))
                                        .foregroundStyle(sv.passed ? .green : .orange)
                                } else {
                                    Text("Untested").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        GridRow {
                            Text("Effective R_eff").font(.caption).foregroundStyle(.secondary)
                            ForEach(items) { p in
                                if let sv = p.lastStressVerdict {
                                    Text(sv.hasCableDropCompensation
                                         ? "Compensated"
                                         : String(format: "%.0f mΩ (%@)", sv.effectiveResistanceMOhm, sv.confidence))
                                        .font(.system(.subheadline, design: .monospaced))
                                        .foregroundStyle(sv.hasCableDropCompensation ? .green : .primary)
                                } else {
                                    Text("—").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        GridRow {
                            Text("Times Connected").font(.caption).foregroundStyle(.secondary)
                            ForEach(items) { p in
                                Text("\(p.timesConnected)×").font(.system(.subheadline, design: .monospaced))
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private var sessionsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !monitor.savedSessions.isEmpty {
                let totalWh = monitor.savedSessions.reduce(0.0) { $0 + $1.batteryStoredWh }
                let avgPeakW = monitor.savedSessions.reduce(0.0) { $0 + $1.peakInputWatts } / Double(monitor.savedSessions.count)

                HStack(spacing: 10) {
                    Text(String(format: "%d session(s) · %.1f Wh stored · Avg peak %.1f W", monitor.savedSessions.count, totalWh, avgPeakW))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Export CSV…") {
                        AlertAndLaunchManager.shared.saveTextFile(
                            defaultFilename: "voltscope-sessions.csv",
                            content: exportSessionsCSV()
                        )
                        monitor.showToast("Exported sessions CSV")
                    }
                    Button("Delete Selected", role: .destructive) {
                        for id in selectedSessionIDs {
                            monitor.deleteSession(id: id)
                        }
                        selectedSessionIDs.removeAll()
                        monitor.showToast("Deleted selected session(s)")
                    }
                    .disabled(selectedSessionIDs.isEmpty)
                }
                .controlSize(.small)
            }

            if monitor.savedSessions.isEmpty {
                ContentUnavailableView(
                    L10n.tr("No Completed Charging Sessions"),
                    systemImage: "chart.bar.xaxis",
                    description: Text(L10n.tr("Sessions lasting 60+ seconds are automatically logged when you unplug, tracking Wh delivered, waste heat, and peak battery temperature."))
                )
            } else {
                Table(monitor.savedSessions, selection: $selectedSessionIDs) {
                    TableColumn(L10n.tr("Charger"), value: \.chargerName)
                    TableColumn("SoC Δ") { s in
                        Text("\(s.startSoc)% → \(s.endSoc)%").font(.system(.body, design: .monospaced)).monospacedDigit()
                    }
                    .width(95)
                    TableColumn(L10n.tr("Duration")) { s in
                        Text(L10n.tr("%.0f min", s.durationMinutes)).font(.system(.body, design: .monospaced)).monospacedDigit()
                    }
                    .width(80)
                    TableColumn(L10n.tr("Peak W")) { s in
                        Text(String(format: "%.1f W", s.peakInputWatts)).font(.system(.body, design: .monospaced)).monospacedDigit()
                    }
                    .width(75)
                    TableColumn(L10n.tr("Wall / Stored / Heat")) { s in
                        Text(String(format: "%.1f / %.1f / %.1f Wh", s.wallInputWh, s.batteryStoredWh, s.wasteHeatWh))
                            .font(.system(.caption, design: .monospaced))
                            .monospacedDigit()
                    }
                    TableColumn(L10n.tr("Peak Temp")) { s in
                        Text(s.peakBatteryTempC.map { String(format: "%.1f °C", $0) } ?? "—")
                            .font(.system(.caption, design: .monospaced))
                            .monospacedDigit()
                    }
                    .width(80)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func exportSessionsCSV() -> String {
        var rows = ["StartedAt,EndedAt,Charger,StartSoC,EndSoC,DurationMin,PeakInputW,WallInputWh,BatteryStoredWh,WasteHeatWh,PeakTempC,EstCost"]
        let fmt = ISO8601DateFormatter()
        for s in monitor.savedSessions {
            let cleanName = s.chargerName.replacingOccurrences(of: ",", with: " ")
            let temp = s.peakBatteryTempC.map { String(format: "%.1f", $0) } ?? ""
            rows.append(String(
                format: "%@,%@,%@,%d,%d,%.1f,%.1f,%.2f,%.2f,%.2f,%@,%.4f",
                fmt.string(from: s.startedAt), fmt.string(from: s.endedAt), cleanName,
                s.startSoc, s.endSoc, s.durationMinutes, s.peakInputWatts,
                s.wallInputWh, s.batteryStoredWh, s.wasteHeatWh, temp, s.estimatedCost
            ))
        }
        return rows.joined(separator: "\n")
    }
}
