import ChargerCore
import SwiftUI

private struct PopoverBodyHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MenuBarPopoverView: View {
    let monitor: PowerTelemetryMonitor
    @AppStorage(MenuBarConfig.storageKey) private var menuBarConfigJSON: String = ""
    @AppStorage(MenuBarConfig.legacyFormatKey) private var legacyMenuBarFormat: String = "wattsAndSoc"
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    @State private var isCustomizing: Bool = false
    @State private var measuredBodyHeight: CGFloat = 390

    private var config: MenuBarConfig {
        MenuBarConfig.decode(from: menuBarConfigJSON, legacyFormat: legacyMenuBarFormat)
    }

    private func updateConfig(_ mutate: (inout MenuBarConfig) -> Void) {
        var next = config
        mutate(&next)
        menuBarConfigJSON = next.encodedJSON()
    }

    private func visibleSections(for pop: PopoverConfig, snap: ChargerSnapshot, ext: ExtendedSystemTelemetry) -> [PopoverSectionID] {
        pop.orderedEnabledSections.filter { sec in
            switch sec {
            case .powerAdapter: return snap.isExternalConnected
            case .fans: return !ext.fans.isEmpty
            case .topProcesses: return !ext.topProcesses.isEmpty
            case .chargeLimiter: return monitor.chargeLimiter.isOptInEnabled
            case .powerSplit, .usageHistory, .powerAndTime, .batteryHealth: return true
            }
        }
    }

    var body: some View {
        let snap = monitor.snapshot
        let b = snap.battery
        let ext = monitor.extended
        let cfg = config
        let pop = cfg.popover
        let isCompact = (pop.density == .compact)
        let activeSections = visibleSections(for: pop, snap: snap, ext: ext)

        VStack(alignment: .leading, spacing: 0) {
            // 0. Customizable Hero Header
            heroHeader(snap: snap, battery: b, ext: ext, pop: pop)

            if isCustomizing {
                Divider()
                inlineCustomizer(cfg: cfg, pop: pop)
                    .frame(height: min(CGFloat(pop.maxBodyHeight), 430))
            } else if !activeSections.isEmpty {
                Divider()

                // Explicit measured height prevents macOS MenuBarExtra(.window) from collapsing ScrollView to 0px.
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: isCompact ? 8 : 11) {
                        ForEach(activeSections) { section in
                            sectionView(section, snap: snap, battery: b, ext: ext, pop: pop, isCompact: isCompact)
                        }
                    }
                    .padding(.horizontal, isCompact ? 12 : 14)
                    .padding(.vertical, isCompact ? 8 : 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: PopoverBodyHeightKey.self, value: geo.size.height)
                        }
                    )
                }
                .onPreferenceChange(PopoverBodyHeightKey.self) { height in
                    if height > 1 {
                        measuredBodyHeight = ceil(height)
                    }
                }
                .frame(height: min(CGFloat(pop.maxBodyHeight), max(60, measuredBodyHeight)))
            }

            Divider()

            // 2. Pinned Footer Actions
            HStack(spacing: 6) {
                Button(L10n.tr("Open Inspector")) {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: [])

                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isCustomizing.toggle()
                    }
                } label: {
                    Image(systemName: isCustomizing ? "checkmark" : "slider.horizontal.3")
                }
                .tint(isCustomizing ? .accentColor : nil)
                .help(isCustomizing ? L10n.tr("Done Customizing") : L10n.tr("Customize Popover & Menu Bar"))

                Button {
                    monitor.refreshNow()
                    monitor.refreshExtendedNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help(L10n.tr("Refresh Now"))

                Button {
                    openSettings()
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Image(systemName: "gearshape")
                }
                .help(L10n.tr("All Settings"))

                Button(L10n.tr("Quit")) {
                    NSApp.terminate(nil)
                }
            }
            .controlSize(.small)
            .padding(.horizontal, isCompact ? 12 : 14)
            .padding(.vertical, isCompact ? 8 : 10)
        }
        .frame(width: CGFloat(pop.width.points))
    }

    // MARK: - Hero Header

    private func heroHeader(
        snap: ChargerSnapshot,
        battery b: BatteryDeepSnapshot,
        ext: ExtendedSystemTelemetry,
        pop: PopoverConfig
    ) -> some View {
        let ringSize: CGFloat = pop.compactHeroHeader ? 34 : 44
        let primaryText: String = {
            switch pop.heroMetric {
            case .autoPower:
                return snap.isExternalConnected
                    ? String(format: "%.1f W In", snap.liveInputWatts)
                    : String(format: "-%.1f W", snap.liveSystemLoadWatts)
            case .netBattery:
                return String(format: "%+.1f W Bat", snap.liveBatteryWatts)
            case .batteryPercent:
                return "\(b.socMacOS)% SoC"
            case .timeRemaining:
                return formattedTimeRemaining(snap: snap, policy: ext.powerPolicy)
            }
        }()

        return HStack(spacing: pop.compactHeroHeader ? 10 : 12) {
            if pop.showHeroRing {
                ZStack {
                    Circle()
                        .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: pop.compactHeroHeader ? 3.2 : 4)
                    Circle()
                        .trim(from: 0, to: Double(min(100, max(0, b.socMacOS))) / 100.0)
                        .stroke(
                            snap.isExternalConnected ? Color.green : (b.socMacOS <= 20 ? Color.orange : Color.accentColor),
                            style: StrokeStyle(lineWidth: pop.compactHeroHeader ? 3.2 : 4, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    Text("\(b.socMacOS)%")
                        .font(.system(size: pop.compactHeroHeader ? 9.5 : 11, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                }
                .frame(width: ringSize, height: ringSize)
            }

            VStack(alignment: .leading, spacing: pop.compactHeroHeader ? 1 : 2) {
                HStack(spacing: 6) {
                    Text(primaryText)
                        .font(.system(pop.compactHeroHeader ? .subheadline : .headline, design: .monospaced).weight(.bold))
                        .monospacedDigit()
                    if !pop.showHeroRing && pop.heroMetric != .batteryPercent {
                        Text("· \(b.socMacOS)%")
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    if pop.showHeroGradeBadge && snap.isExternalConnected {
                        StatusBadge(
                            text: L10n.tr("Grade %@ (%d)", monitor.score.grade.rawValue, monitor.score.totalScore),
                            color: monitor.score.totalScore >= 82 ? .green : (monitor.score.totalScore >= 70 ? .accentColor : .orange)
                        )
                    }
                }
                if !pop.compactHeroHeader {
                    Text(
                        snap.isExternalConnected
                            ? (snap.adapter?.displayTitle ?? L10n.tr("External Power")) + " · " + monitor.intelligence.phase.localizedLabel
                            : L10n.tr("On Battery") + " · " + formattedTimeRemaining(snap: snap, policy: ext.powerPolicy)
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            Spacer()
        }
        .padding(.horizontal, pop.density == .compact ? 12 : 14)
        .padding(.vertical, pop.compactHeroHeader ? 8 : 11)
    }

    // MARK: - Modular Popover Sections

    @ViewBuilder
    private func sectionView(
        _ section: PopoverSectionID,
        snap: ChargerSnapshot,
        battery b: BatteryDeepSnapshot,
        ext: ExtendedSystemTelemetry,
        pop: PopoverConfig,
        isCompact: Bool
    ) -> some View {
        switch section {
        case .powerSplit:
            powerSplitStrip(snap: snap, isCompact: isCompact)

        case .usageHistory:
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L10n.tr("USAGE HISTORY"))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text(L10n.tr("24h · green = AC"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                if !ext.usageHistory.isEmpty {
                    UsageHistoryBarChart(buckets: ext.usageHistory, height: isCompact ? 42 : 52)
                } else {
                    Text(L10n.tr("Collecting power log…"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(height: isCompact ? 42 : 52, alignment: .center)
                }
            }

        case .powerAndTime:
            VStack(alignment: .leading, spacing: isCompact ? 3 : 4) {
                sectionHeader(L10n.tr("Power & Time"))
                compactRow(L10n.tr("Source"), snap.isExternalConnected ? L10n.tr("AC Power") : L10n.tr("Battery"), tint: snap.isExternalConnected ? .green : .primary)
                compactRow(
                    snap.isExternalConnected ? L10n.tr("Time to full") : L10n.tr("Time remaining"),
                    formattedTimeRemaining(snap: snap, policy: ext.powerPolicy)
                )
                compactRow(
                    L10n.tr("System / Battery"),
                    String(format: "%.1f W / %+.1f W", snap.liveSystemLoadWatts, snap.liveBatteryWatts),
                    tint: snap.liveBatteryWatts >= 0 ? .green : .orange
                )
                if snap.isExternalConnected {
                    compactRow(
                        L10n.tr("Bottleneck"),
                        monitor.intelligence.bottleneck.localizedLimitingFactor,
                        tint: severityColor(monitor.intelligence.bottleneck.severity)
                    )
                } else if let rt = monitor.intelligence.runtimeProfile {
                    let lightH = rt.lightLoadMinutes / 60
                    let lightM = rt.lightLoadMinutes % 60
                    let heavyH = rt.heavyLoadMinutes / 60
                    let heavyM = rt.heavyLoadMinutes % 60
                    compactRow(
                        L10n.tr("Light / Heavy Est."),
                        String(format: "%dh%02dm / %dh%02dm", lightH, lightM, heavyH, heavyM),
                        tint: .secondary
                    )
                }
            }

        case .batteryHealth:
            VStack(alignment: .leading, spacing: isCompact ? 4 : 6) {
                sectionHeader(L10n.tr("Battery Health"))
                HStack {
                    Text(L10n.tr("Health %.1f%% · %d cycles", b.healthPercent, b.cycleCount))
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                    Spacer()
                    Text("\(b.nominalChargeCapacityMah ?? b.rawMaxCapacityMah) / \(b.designCapacityMah) mAh")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    let frac = min(1.0, max(0.0, b.healthPercent / 100.0))
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(Color(nsColor: .separatorColor).opacity(0.45))
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(b.healthPercent >= 80 ? Color.green : Color.orange)
                            .frame(width: geo.size.width * frac)
                    }
                }
                .frame(height: 5)

                VStack(spacing: 3) {
                    compactRow(
                        L10n.tr("Temperature"),
                        (monitor.batteryHealth.peakBatteryTempC ?? b.temperatureC).map { String(format: "%.1f °C", $0) } ?? "—"
                    )
                    compactRow(L10n.tr("Pack Voltage / Current"), "\(b.voltageMv.map { String(format: "%.2f V", Double($0) / 1000.0) } ?? "—") · \(b.instantAmperageMa ?? b.amperageMa ?? 0) mA")
                }
            }

        case .powerAdapter:
            VStack(alignment: .leading, spacing: 3) {
                sectionHeader(L10n.tr("Power Adapter"))
                compactRow(
                    L10n.tr("Power"),
                    snap.adapter.map { L10n.tr("%.1f W / %d W rated", snap.liveInputWatts, $0.watts) } ?? L10n.tr("Connected")
                )
                compactRow(
                    "VBUS / IBUS",
                    "\(snap.liveVbusVolts.map { String(format: "%.2f V", $0) } ?? "—") · \(snap.liveIbusAmps.map { String(format: "%.2f A", $0) } ?? "—")"
                )
                if let port = snap.activePowerPort {
                    let orient = port.plugOrientation.map { $0 != "Unplugged" ? " · \($0)" : "" } ?? ""
                    compactRow(L10n.tr("Active Port"), port.name.replacingOccurrences(of: "Port-", with: "") + orient)
                }
            }

        case .fans:
            VStack(alignment: .leading, spacing: 4) {
                sectionHeader(L10n.tr("Cooling Fans"))
                ForEach(ext.fans) { fan in
                    HStack(spacing: 8) {
                        Text(fan.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ProgressView(value: fan.loadPercent, total: 100)
                            .controlSize(.mini)
                        Text(String(format: "%.0f RPM", fan.currentRPM))
                            .font(.system(.caption, design: .monospaced))
                            .monospacedDigit()
                            .frame(width: 64, alignment: .trailing)
                    }
                }
            }

        case .topProcesses:
            VStack(alignment: .leading, spacing: 3) {
                sectionHeader(L10n.tr("Top Processes (Est. CPU Share)"))
                ForEach(ext.topProcesses.prefix(pop.topProcessCount)) { p in
                    HStack(spacing: 6) {
                        Text(p.name)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if p.hasSleepAssertion {
                            Circle().fill(.orange).frame(width: 5, height: 5).help(L10n.tr("Preventing sleep"))
                        }
                        Spacer()
                        Text(String(format: "%.0f%% · ~%.1f W", p.cpuPercent, p.estimatedWatts))
                            .font(.system(.caption, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }

        case .chargeLimiter:
            VStack(alignment: .leading, spacing: 5) {
                sectionHeader(L10n.tr("Charge Limiter"))
                HStack(spacing: 6) {
                    Button(L10n.tr("%d%% Cap", monitor.chargeLimiter.configuredTargetPct)) {
                        monitor.setChargeLimiterMode(.limit(
                            targetPct: monitor.chargeLimiter.configuredTargetPct,
                            sailingDelta: monitor.chargeLimiter.configuredSailingDelta
                        ))
                    }
                    Button(L10n.tr("Pause")) {
                        monitor.setChargeLimiterMode(.paused)
                    }
                    Button(L10n.tr("Top-Up")) {
                        monitor.setChargeLimiterMode(.topUpTo100)
                    }
                    Spacer()
                    Button(L10n.tr("Reset")) {
                        Task { await monitor.chargeLimiter.emergencyResetSMCAsync(privileged: true) }
                    }
                    .tint(.red)
                }
                .controlSize(.small)
                .disabled(monitor.chargeLimiter.isHelperBusy)
            }
        }
    }

    private func powerSplitStrip(snap: ChargerSnapshot, isCompact: Bool) -> some View {
        let inW = snap.liveInputWatts
        let sysW = snap.liveSystemLoadWatts
        let batW = snap.liveBatteryWatts
        let total = max(1.0, max(inW, sysW + max(0, batW)))
        let sysFrac = min(1.0, max(0, sysW / total))
        let batFrac = min(1.0 - sysFrac, max(0, max(0, batW) / total))

        return VStack(spacing: isCompact ? 5 : 6) {
            HStack(spacing: 0) {
                miniBenchCell(L10n.tr("DC-IN"), value: String(format: "%.1f W", inW), tint: snap.isExternalConnected ? .green : .secondary)
                Divider().frame(height: 24)
                miniBenchCell(L10n.tr("SYSTEM"), value: String(format: "%.1f W", sysW), tint: .accentColor)
                Divider().frame(height: 24)
                miniBenchCell(L10n.tr("BATTERY"), value: String(format: "%+.1f W", batW), tint: batW > 0.5 ? .green : (batW < -0.5 ? .orange : .secondary))
            }
            .padding(.vertical, isCompact ? 5 : 6)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.5)
            )

            GeometryReader { geo in
                HStack(spacing: 1) {
                    Rectangle().fill(Color.accentColor).frame(width: geo.size.width * sysFrac)
                    if batFrac > 0.005 {
                        Rectangle().fill(Color.green).frame(width: geo.size.width * batFrac)
                    }
                    Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.45))
                }
                .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            }
            .frame(height: 4)
        }
    }

    private func miniBenchCell(_ label: String, value: String, tint: Color) -> some View {
        VStack(spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Inline Quick-Customize Drawer (Right Inside Popover)

    private func inlineCustomizer(cfg: MenuBarConfig, pop: PopoverConfig) -> some View {
        let ordered = PopoverConfig.normalizedOrder(pop.sectionOrder)

        return ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text(L10n.tr("CUSTOMIZE MENU BAR & POPOVER"))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.tr("Full Settings…")) {
                        isCustomizing = false
                        openSettings()
                        NSApp.activate(ignoringOtherApps: true)
                    }
                    .controlSize(.mini)
                }

                // Quick Menu Bar Presets
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.tr("Menu Bar Style Presets"))
                        .font(.caption.weight(.medium))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 5)], spacing: 5) {
                        presetChip(L10n.tr("Standard"), .standard)
                        presetChip(L10n.tr("Stacked"), .compactStacked)
                        presetChip(L10n.tr("Live Graph"), .benchOscilloscope)
                        presetChip(L10n.tr("Radial Dial"), .radialDial)
                        presetChip(L10n.tr("Detailed"), .proBench)
                        presetChip(L10n.tr("Pill Only"), .minimalGauge)
                    }
                }

                Divider()

                // Popover Layout & Hero Options
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("Popover Layout & Header"))
                        .font(.caption.weight(.medium))

                    HStack {
                        Text(L10n.tr("Width"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker(L10n.tr("Width"), selection: Binding(
                            get: { pop.width },
                            set: { v in updateConfig { $0.popover.width = v } }
                        )) {
                            Text("320").tag(PopoverWidthOption.compact)
                            Text("364").tag(PopoverWidthOption.standard)
                            Text("420").tag(PopoverWidthOption.wide)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 155)
                    }

                    HStack {
                        Text(L10n.tr("Density"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker(L10n.tr("Density"), selection: Binding(
                            get: { pop.density },
                            set: { v in updateConfig { $0.popover.density = v } }
                        )) {
                            Text(L10n.tr("Compact")).tag(PopoverDensity.compact)
                            Text(L10n.tr("Comfortable")).tag(PopoverDensity.comfortable)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 155)
                    }

                    HStack(spacing: 12) {
                        Toggle(L10n.tr("SoC Ring"), isOn: Binding(
                            get: { pop.showHeroRing },
                            set: { v in updateConfig { $0.popover.showHeroRing = v } }
                        ))
                        Toggle(L10n.tr("Grade Badge"), isOn: Binding(
                            get: { pop.showHeroGradeBadge },
                            set: { v in updateConfig { $0.popover.showHeroGradeBadge = v } }
                        ))
                        Toggle(L10n.tr("Compact Hero"), isOn: Binding(
                            get: { pop.compactHeroHeader },
                            set: { v in updateConfig { $0.popover.compactHeroHeader = v } }
                        ))
                    }
                    .toggleStyle(.checkbox)
                    .font(.caption)
                }

                Divider()

                // Toggle & Reorder Popover Sections
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.tr("Popover Sections & Order"))
                        .font(.caption.weight(.medium))

                    ForEach(Array(ordered.enumerated()), id: \.element) { idx, sec in
                        HStack(spacing: 6) {
                            Toggle(sec.label, isOn: Binding(
                                get: { pop.isEnabled(sec) },
                                set: { enabled in
                                    updateConfig { $0.popover.setEnabled(sec, enabled) }
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .font(.caption)
                            .lineLimit(1)
                            Spacer()
                            Button {
                                guard idx > 0 else { return }
                                updateConfig {
                                    var list = PopoverConfig.normalizedOrder($0.popover.sectionOrder)
                                    list.swapAt(idx, idx - 1)
                                    $0.popover.sectionOrder = list
                                }
                            } label: {
                                Image(systemName: "chevron.up")
                            }
                            .buttonStyle(.borderless)
                            .disabled(idx == 0)

                            Button {
                                guard idx + 1 < ordered.count else { return }
                                updateConfig {
                                    var list = PopoverConfig.normalizedOrder($0.popover.sectionOrder)
                                    list.swapAt(idx, idx + 1)
                                    $0.popover.sectionOrder = list
                                }
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .buttonStyle(.borderless)
                            .disabled(idx + 1 >= ordered.count)
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private func presetChip(_ title: String, _ preset: MenuBarConfig) -> some View {
        Button(title) {
            updateConfig { current in
                let savedPopover = current.popover
                current = preset
                current.popover = savedPopover
            }
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Helpers

    private func compactRow(_ key: String, _ value: String, tint: Color = .primary) -> some View {
        HStack {
            Text(key)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        HStack(spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.tertiary)
                .fixedSize()
            VStack { Divider() }
        }
    }

    private func formattedTimeRemaining(snap: ChargerSnapshot, policy: SystemPowerPolicy) -> String {
        if snap.isExternalConnected {
            if snap.battery.socMacOS >= 100 { return L10n.tr("Full") }
            if let mins = snap.battery.avgTimeToFullMin ?? monitor.intelligence.eta.minutesTo100 {
                return mins == 0 ? L10n.tr("Full") : String(format: "%dh %02dm", mins / 60, mins % 60)
            }
            if snap.liveBatteryWatts < -0.5 { return L10n.tr("Draining on AC") }
            return L10n.tr("Holding")
        } else {
            if let mins = snap.battery.timeRemainingMin, mins > 0, mins < 6000 {
                return String(format: "%dh %02dm", mins / 60, mins % 60)
            }
            if let txt = policy.pmsetTimeRemainingText, !txt.isEmpty {
                return txt
            }
            return L10n.tr("Calculating…")
        }
    }
}
