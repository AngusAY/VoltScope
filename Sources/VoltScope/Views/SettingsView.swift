import AppKit
import ChargerCore
import SwiftUI

struct SettingsView: View {
    let monitor: PowerTelemetryMonitor
    @Bindable var updateService: UpdateService

    @AppStorage(MenuBarConfig.storageKey) private var menuBarConfigJSON: String = ""
    @AppStorage(MenuBarConfig.legacyFormatKey) private var legacyMenuBarFormat: String = "wattsAndSoc"
    @AppStorage("enable80Reminder") private var enable80Reminder: Bool = false
    @AppStorage("enable20Reminder") private var enable20Reminder: Bool = false
    @AppStorage("enablePowerDropAlert") private var enablePowerDropAlert: Bool = false
    @AppStorage("powerDropThresholdWatts") private var powerDropThresholdWatts: Int = 30
    @AppStorage("enableTempAlert") private var enableTempAlert: Bool = false
    @AppStorage("tempAlertThresholdC") private var tempAlertThresholdC: Int = 40
    @AppStorage("useCustomTargetWatts") private var useCustomTargetWatts: Bool = false
    @AppStorage("customTargetWattsValue") private var customTargetWattsValue: Int = 96
    @AppStorage("chargeLimiterOptIn") private var optInLimiter: Bool = false
    @AppStorage("restoreNormalOnQuit") private var restoreOnQuit: Bool = true
    @AppStorage("heatProtectionEnabled") private var heatProtectionEnabled: Bool = false
    @AppStorage("heatProtectionTempC") private var heatProtectionTempC: Int = 40

    @State private var languageManager = LanguageManager.shared
    @State private var selectedTab: Int = 0
    @State private var editingBatteryProfile: Bool = false
    @State private var launchAtLogin: Bool = AlertAndLaunchManager.shared.isLaunchAtLoginEnabled
    @State private var smcProbeOutput: String?
    @State private var launchError: String?
    @State private var daemonError: String?

    private var menuBarConfig: MenuBarConfig {
        MenuBarConfig.decode(from: menuBarConfigJSON, legacyFormat: legacyMenuBarFormat)
    }

    private func updateMenuBar(_ mutate: (inout MenuBarConfig) -> Void) {
        var cfg = menuBarConfig
        mutate(&cfg)
        menuBarConfigJSON = cfg.encodedJSON()
    }

    private func updateActiveProfile(_ mutate: (inout MenuBarStatusProfile) -> Void) {
        updateMenuBar { cfg in
            if cfg.separateBatteryProfile && editingBatteryProfile {
                mutate(&cfg.batteryProfile)
            } else {
                mutate(&cfg.primaryProfile)
            }
        }
    }

    var body: some View {
        let _ = languageManager.revision
        TabView(selection: $selectedTab) {
            menuBarTab
                .tabItem { Label(L10n.tr("Menu Bar"), systemImage: "menubar.rectangle") }
                .tag(0)

            popoverTab
                .tabItem { Label(L10n.tr("Popover"), systemImage: "rectangle.grid.1x2") }
                .tag(1)

            generalTab
                .tabItem { Label(L10n.tr("General"), systemImage: "gearshape") }
                .tag(2)

            chargeLimiterTab
                .tabItem { Label(L10n.tr("Charge Limiter"), systemImage: "bolt.shield") }
                .tag(3)

            aboutTab
                .tabItem { Label(L10n.tr("About"), systemImage: "info.circle") }
                .tag(4)
        }
        .frame(width: 650, height: 650)
        .onAppear {
            optInLimiter = monitor.chargeLimiter.isOptInEnabled
            restoreOnQuit = monitor.chargeLimiter.restoreNormalOnQuit
            monitor.chargeLimiter.refreshDaemonStatus()
            monitor.chargeLimiter.heatProtection = HeatProtectionConfig(
                enabled: heatProtectionEnabled,
                pauseTempC: Double(heatProtectionTempC),
                resumeTempC: Double(heatProtectionTempC - 4)
            )
        }
    }

    // MARK: - Tab 1: Customizable Menu Bar Status Item

    private var menuBarTab: some View {
        let cfg = menuBarConfig
        let profile = (cfg.separateBatteryProfile && editingBatteryProfile) ? cfg.batteryProfile : cfg.primaryProfile
        let recentW = monitor.history.suffix(20).map { pt in
            monitor.snapshot.isExternalConnected ? pt.inputWatts : pt.systemWatts
        }

        return Form {
            Section(L10n.tr("Live Menu Bar Preview & Presets")) {
                HStack(spacing: 12) {
                    Text(cfg.separateBatteryProfile ? (editingBatteryProfile ? L10n.tr("Battery Preview") : L10n.tr("AC Preview")) : L10n.tr("Live Preview"))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 6) {
                        MenuBarStatusView(
                            config: cfg,
                            snapshot: monitor.snapshot,
                            score: monitor.score,
                            intelligence: monitor.intelligence,
                            powerPolicy: monitor.extended.powerPolicy,
                            peakTempC: monitor.batteryHealth.peakBatteryTempC,
                            fans: monitor.extended.fans,
                            recentWatts: recentW,
                            profileOverride: profile
                        )
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 0.75)
                    )
                }

                HStack(spacing: 6) {
                    Text(L10n.tr("Presets:"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(L10n.tr("Standard")) { applyPreset(.standard) }
                    Button(L10n.tr("Stacked")) { applyPreset(.compactStacked) }
                    Button(L10n.tr("Live Graph")) { applyPreset(.benchOscilloscope) }
                    Button(L10n.tr("Radial Dial")) { applyPreset(.radialDial) }
                    Button(L10n.tr("Detailed")) { applyPreset(.proBench) }
                    Button(L10n.tr("Pill Only")) { applyPreset(.minimalGauge) }
                }
                .controlSize(.small)

                Toggle(L10n.tr("Use Separate Layout on AC Power vs On Battery"), isOn: Binding(
                    get: { cfg.separateBatteryProfile },
                    set: { enabled in
                        updateMenuBar { $0.separateBatteryProfile = enabled }
                        if !enabled { editingBatteryProfile = false }
                    }
                ))

                if cfg.separateBatteryProfile {
                    Picker(L10n.tr("Editing Profile"), selection: $editingBatteryProfile) {
                        Text(L10n.tr("On AC Power")).tag(false)
                        Text(L10n.tr("On Battery")).tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }

            Section(L10n.tr("Visual Gauge & Typography")) {
                Picker(L10n.tr("Icon Style"), selection: Binding(
                    get: { profile.iconStyle },
                    set: { val in updateActiveProfile { $0.iconStyle = val } }
                )) {
                    ForEach(MenuBarIconStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }

                if profile.iconStyle != .none {
                    Picker(L10n.tr("Icon Placement"), selection: Binding(
                        get: { profile.iconPosition },
                        set: { val in updateActiveProfile { $0.iconPosition = val } }
                    )) {
                        ForEach(MenuBarIconPosition.allCases) { pos in
                            Text(pos.label).tag(pos)
                        }
                    }
                }

                Picker(L10n.tr("Text Layout"), selection: Binding(
                    get: { profile.layoutStyle },
                    set: { val in updateActiveProfile { $0.layoutStyle = val } }
                )) {
                    ForEach(MenuBarLayoutStyle.allCases) { layout in
                        Text(layout.label).tag(layout)
                    }
                }

                Picker(L10n.tr("Power Readout Mode"), selection: Binding(
                    get: { profile.powerMode },
                    set: { val in updateActiveProfile { $0.powerMode = val } }
                )) {
                    ForEach(MenuBarPowerMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                Picker(L10n.tr("Wattage Precision"), selection: Binding(
                    get: { profile.wattsDecimals },
                    set: { val in updateActiveProfile { $0.wattsDecimals = val } }
                )) {
                    Text(L10n.tr("Whole Watts (e.g. 59W)")).tag(0)
                    Text(L10n.tr("One Decimal (e.g. 58.7W)")).tag(1)
                }

                Picker(L10n.tr("Separator"), selection: Binding(
                    get: { profile.separator },
                    set: { val in updateActiveProfile { $0.separator = val } }
                )) {
                    ForEach(MenuBarSeparator.allCases) { sep in
                        Text(sep.label).tag(sep)
                    }
                }

                HStack {
                    Picker(L10n.tr("Font Size"), selection: Binding(
                        get: { profile.fontSize },
                        set: { val in updateActiveProfile { $0.fontSize = val } }
                    )) {
                        ForEach(MenuBarFontSize.allCases) { sz in
                            Text(sz.label).tag(sz)
                        }
                    }
                    Picker(L10n.tr("Weight"), selection: Binding(
                        get: { profile.fontWeight },
                        set: { val in updateActiveProfile { $0.fontWeight = val } }
                    )) {
                        ForEach(MenuBarFontWeight.allCases) { w in
                            Text(w.label).tag(w)
                        }
                    }
                }

                Picker(L10n.tr("Color Mode"), selection: Binding(
                    get: { profile.colorMode },
                    set: { val in updateActiveProfile { $0.colorMode = val } }
                )) {
                    ForEach(MenuBarColorMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                Toggle(L10n.tr("Monospaced Digits"), isOn: Binding(
                    get: { profile.monospacedFont },
                    set: { val in updateActiveProfile { $0.monospacedFont = val } }
                ))
            }

            Section(L10n.tr("Displayed Metrics & Order")) {
                if !profile.enabledMetrics.isEmpty {
                    ForEach(Array(profile.enabledMetrics.enumerated()), id: \.element) { idx, metric in
                        HStack(spacing: 8) {
                            Toggle(metric.label, isOn: Binding(
                                get: { true },
                                set: { enabled in
                                    if !enabled {
                                        updateActiveProfile { $0.enabledMetrics.removeAll { $0 == metric } }
                                    }
                                }
                            ))
                            Spacer()
                            Button {
                                guard idx > 0 else { return }
                                updateActiveProfile { $0.enabledMetrics.swapAt(idx, idx - 1) }
                            } label: {
                                Image(systemName: "chevron.up")
                            }
                            .buttonStyle(.borderless)
                            .disabled(idx == 0)

                            Button {
                                guard idx + 1 < profile.enabledMetrics.count else { return }
                                updateActiveProfile { $0.enabledMetrics.swapAt(idx, idx + 1) }
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .buttonStyle(.borderless)
                            .disabled(idx + 1 >= profile.enabledMetrics.count)
                        }
                    }
                }

                let inactive = MenuBarMetric.allCases.filter { !profile.enabledMetrics.contains($0) }
                ForEach(inactive) { metric in
                    Toggle(metric.label, isOn: Binding(
                        get: { false },
                        set: { enabled in
                            if enabled {
                                updateActiveProfile { $0.enabledMetrics.append(metric) }
                            }
                        }
                    ))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 2: Customizable Popover Card

    private var popoverTab: some View {
        let pop = menuBarConfig.popover
        let ordered = PopoverConfig.normalizedOrder(pop.sectionOrder)

        return Form {
            Section(L10n.tr("Popover Geometry & Density")) {
                Picker(L10n.tr("Popover Width"), selection: Binding(
                    get: { pop.width },
                    set: { val in updateMenuBar { $0.popover.width = val } }
                )) {
                    ForEach(PopoverWidthOption.allCases) { w in
                        Text(w.label).tag(w)
                    }
                }

                Picker(L10n.tr("Spacing Density"), selection: Binding(
                    get: { pop.density },
                    set: { val in updateMenuBar { $0.popover.density = val } }
                )) {
                    ForEach(PopoverDensity.allCases) { d in
                        Text(d.label).tag(d)
                    }
                }

                Picker(L10n.tr("Max Scroll Height"), selection: Binding(
                    get: { pop.maxBodyHeight },
                    set: { val in updateMenuBar { $0.popover.maxBodyHeight = val } }
                )) {
                    Text(L10n.tr("Short (340 pt)")).tag(340)
                    Text(L10n.tr("Standard (460 pt)")).tag(460)
                    Text(L10n.tr("Tall (580 pt)")).tag(580)
                }

                Stepper(value: Binding(
                    get: { pop.topProcessCount },
                    set: { val in updateMenuBar { $0.popover.topProcessCount = val } }
                ), in: 2...8) {
                    LabeledContent(L10n.tr("Top Processes Shown")) {
                        Text(L10n.tr("%d processes", pop.topProcessCount))
                            .font(.system(.body, design: .monospaced))
                            .monospacedDigit()
                    }
                }
            }

            Section(L10n.tr("Hero Header")) {
                Picker(L10n.tr("Primary Hero Readout"), selection: Binding(
                    get: { pop.heroMetric },
                    set: { val in updateMenuBar { $0.popover.heroMetric = val } }
                )) {
                    ForEach(PopoverHeroMetric.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }

                Toggle(L10n.tr("Show Circular Battery SoC Ring"), isOn: Binding(
                    get: { pop.showHeroRing },
                    set: { val in updateMenuBar { $0.popover.showHeroRing = val } }
                ))
                Toggle(L10n.tr("Show Charger Grade Badge (When Plugged In)"), isOn: Binding(
                    get: { pop.showHeroGradeBadge },
                    set: { val in updateMenuBar { $0.popover.showHeroGradeBadge = val } }
                ))
                Toggle(L10n.tr("Compact Single-Row Hero Header"), isOn: Binding(
                    get: { pop.compactHeroHeader },
                    set: { val in updateMenuBar { $0.popover.compactHeroHeader = val } }
                ))
            }

            Section(L10n.tr("Visible Sections & Display Order")) {
                ForEach(Array(ordered.enumerated()), id: \.element) { idx, section in
                    HStack(spacing: 8) {
                        Toggle(section.label, isOn: Binding(
                            get: { pop.isEnabled(section) },
                            set: { enabled in
                                updateMenuBar { $0.popover.setEnabled(section, enabled) }
                            }
                        ))
                        Spacer()
                        Button {
                            guard idx > 0 else { return }
                            updateMenuBar {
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
                            updateMenuBar {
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

                HStack {
                    Text(L10n.tr("Tip: You can also customize popover sections directly via the slider icon in the popover footer."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.tr("Reset Defaults")) {
                        updateMenuBar { $0.popover = PopoverConfig() }
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func applyPreset(_ preset: MenuBarConfig) {
        var next = preset
        next.popover = menuBarConfig.popover
        menuBarConfigJSON = next.encodedJSON()
    }

    // MARK: - Tab 3: General, Polling, Scoring & Alerts

    private var generalTab: some View {
        Form {
            Section(L10n.tr("Language")) {
                Picker(L10n.tr("Display Language"), selection: $languageManager.selectedLanguage) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.nativeDisplayName).tag(lang)
                    }
                }
                Text(L10n.tr("Switches immediately without restarting VoltScope. Choose System Default to follow macOS Language & Region."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.tr("Polling & Startup")) {
                Picker(L10n.tr("Telemetry Polling Interval"), selection: Binding(
                    get: { monitor.pollingIntervalSeconds },
                    set: { monitor.pollingIntervalSeconds = $0 }
                )) {
                    Text(L10n.tr("1.0 second (Fast)")).tag(1.0)
                    Text(L10n.tr("2.0 seconds (Balanced)")).tag(2.0)
                    Text(L10n.tr("5.0 seconds (Low Overhead)")).tag(5.0)
                }

                Toggle(L10n.tr("Launch VoltScope at Login"), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        launchError = AlertAndLaunchManager.shared.setLaunchAtLogin(newValue)
                    }
                if let err = launchError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            }

            Section(L10n.tr("Software Updates")) {
                LabeledContent(L10n.tr("Installed Version")) {
                    Text("v\(updateService.currentVersion.description)")
                        .font(.system(.body, design: .monospaced))
                }

                Toggle(L10n.tr("Automatically Check for Updates Daily"), isOn: $updateService.autoCheckEnabled)
                    .disabled(!updateService.isSparkleAvailable)

                HStack(spacing: 10) {
                    Button(L10n.tr("Check for Updates…")) {
                        updateService.checkForUpdates()
                    }
                    .disabled(!updateService.canCheckForUpdates)

                    if !updateService.isSparkleAvailable {
                        Text(L10n.tr("Sparkle active in packaged .app builds"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if let checked = updateService.lastCheckedAt {
                    Text(L10n.tr("Last checked: %@", checked.formatted(date: .abbreviated, time: .shortened)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(L10n.tr("Signed in-app updates via Sparkle (EdDSA-verified). Checks only contact GitHub Releases when triggered or enabled."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.tr("Mac Power Target & Scoring Calibration")) {
                LabeledContent(L10n.tr("Detected Mac Profile")) {
                    Text("\(monitor.snapshot.macProfile.displayName) (\(monitor.snapshot.macProfile.modelIdentifier))")
                        .font(.system(.body, design: .monospaced))
                }
                Toggle(L10n.tr("Override Fast-Charge Target Wattage"), isOn: $useCustomTargetWatts)
                    .onChange(of: useCustomTargetWatts) { _, enabled in
                        monitor.customTargetWatts = enabled ? customTargetWattsValue : nil
                    }
                if useCustomTargetWatts {
                    Stepper(value: $customTargetWattsValue, in: 20...240, step: 5) {
                        LabeledContent(L10n.tr("Custom Target Wattage")) {
                            Text("\(customTargetWattsValue) W")
                                .font(.system(.body, design: .monospaced))
                                .monospacedDigit()
                        }
                    }
                    .onChange(of: customTargetWattsValue) { _, val in
                        if useCustomTargetWatts { monitor.customTargetWatts = val }
                    }
                }
            }

            Section(L10n.tr("Alerts, Energy Cost & Privacy")) {
                Toggle(L10n.tr("Notify at 80% Charge (Read-Only Reminder)"), isOn: $enable80Reminder)
                Toggle(L10n.tr("Notify at 20% Low Battery"), isOn: $enable20Reminder)
                Toggle(L10n.tr("Notify if Charger Power Drops Below Threshold"), isOn: $enablePowerDropAlert)
                if enablePowerDropAlert {
                    Stepper(value: $powerDropThresholdWatts, in: 10...140, step: 5) {
                        LabeledContent(L10n.tr("Power Drop Threshold")) {
                            Text("\(powerDropThresholdWatts) W")
                                .font(.system(.body, design: .monospaced))
                                .monospacedDigit()
                        }
                    }
                }
                Toggle(L10n.tr("Notify if Battery Temperature Exceeds Threshold"), isOn: $enableTempAlert)
                if enableTempAlert {
                    Stepper(value: $tempAlertThresholdC, in: 34...50, step: 1) {
                        LabeledContent(L10n.tr("High Temperature Threshold")) {
                            Text("\(tempAlertThresholdC) °C")
                                .font(.system(.body, design: .monospaced))
                                .monospacedDigit()
                        }
                    }
                }
                Toggle(L10n.tr("Redact Serial Numbers & UUIDs on Export"), isOn: Binding(
                    get: { monitor.redactSerialsOnExport },
                    set: { monitor.redactSerialsOnExport = $0 }
                ))

                HStack {
                    Text(L10n.tr("Electricity Rate"))
                    Spacer()
                    Picker(L10n.tr("Currency"), selection: Binding(
                        get: { monitor.currencySymbol },
                        set: { monitor.currencySymbol = $0 }
                    )) {
                        Text("$").tag("$")
                        Text("€").tag("€")
                        Text("£").tag("£")
                        Text("¥").tag("¥")
                        Text("HK$").tag("HK$")
                    }
                    .labelsHidden()
                    .frame(width: 68)
                    TextField("0.18", value: Binding(
                        get: { monitor.electricityRatePerKWh },
                        set: { monitor.electricityRatePerKWh = max(0, $0) }
                    ), format: .number.precision(.fractionLength(2...4)))
                    .frame(width: 76)
                    .multilineTextAlignment(.trailing)
                    .font(.system(.body, design: .monospaced))
                    Text("/kWh")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 4: Active Hardware Charge Limiter

    private var chargeLimiterTab: some View {
        Form {
            Section(L10n.tr("Active Hardware Charge Limiter (Opt-In · AppleSMC)")) {
                Toggle(L10n.tr("Enable Active Charge Limiter Controls"), isOn: $optInLimiter)
                    .onChange(of: optInLimiter) { _, enabled in
                        monitor.chargeLimiter.isOptInEnabled = enabled
                        if !enabled {
                            monitor.chargeLimiter.mode = .off
                        }
                    }
                Toggle(L10n.tr("Restore Normal SMC Charging on Quit"), isOn: $restoreOnQuit)
                    .onChange(of: restoreOnQuit) { _, val in
                        monitor.chargeLimiter.restoreNormalOnQuit = val
                    }
                    .disabled(!optInLimiter)

                LabeledContent(L10n.tr("Privileged Background Daemon")) {
                    HStack(spacing: 8) {
                        Text(monitor.chargeLimiter.daemonStatusText)
                            .font(.caption)
                            .foregroundStyle(monitor.chargeLimiter.isDaemonEnabled ? .green : .secondary)
                        if monitor.chargeLimiter.isDaemonEnabled {
                            Button(L10n.tr("Remove Helper")) {
                                daemonError = monitor.chargeLimiter.setDaemonInstalled(false)
                            }
                            .controlSize(.small)
                        } else {
                            Button(L10n.tr("Enable Background Helper")) {
                                daemonError = monitor.chargeLimiter.setDaemonInstalled(true)
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .disabled(!optInLimiter)
                if let err = daemonError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }

                HStack {
                    Toggle(L10n.tr("Heat Protection (Pause Charging When Hot)"), isOn: $heatProtectionEnabled)
                        .onChange(of: heatProtectionEnabled) { _, val in
                            monitor.chargeLimiter.heatProtection.enabled = val
                        }
                        .disabled(!optInLimiter)
                    HelpPopoverButton(term: .heatProtection)
                }
                if !optInLimiter {
                    Text(L10n.tr("Enable Active Charge Limiter Controls above to use Heat Protection, MagSafe LED, and SMC daemon controls."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if heatProtectionEnabled && optInLimiter {
                    Stepper(value: $heatProtectionTempC, in: 35...46, step: 1) {
                        LabeledContent(L10n.tr("Pause Threshold")) {
                            Text(L10n.tr("%d °C (resumes ≤ %d °C)", heatProtectionTempC, heatProtectionTempC - 4))
                                .font(.system(.body, design: .monospaced))
                                .monospacedDigit()
                        }
                    }
                    .onChange(of: heatProtectionTempC) { _, val in
                        monitor.chargeLimiter.heatProtection.pauseTempC = Double(val)
                        monitor.chargeLimiter.heatProtection.resumeTempC = Double(val - 4)
                    }
                }

                if optInLimiter && monitor.snapshot.smcSensors.aclcRaw != nil {
                    Picker(L10n.tr("MagSafe 3 LED Mode (ACLC)"), selection: Binding(
                        get: { monitor.chargeLimiter.magSafeLEDMode },
                        set: { newLED in
                            Task {
                                let res = await monitor.chargeLimiter.setMagSafeLEDAsync(newLED, privileged: true)
                                smcProbeOutput = res.message
                            }
                        }
                    )) {
                        Text(L10n.tr("System Auto (0x01)")).tag(AppleSMCClient.MagSafeLEDMode.auto)
                        Text(L10n.tr("Force Green (0x03)")).tag(AppleSMCClient.MagSafeLEDMode.green)
                        Text(L10n.tr("Force Amber (0x04)")).tag(AppleSMCClient.MagSafeLEDMode.amber)
                        Text(L10n.tr("Off (0x00)")).tag(AppleSMCClient.MagSafeLEDMode.off)
                    }
                    .disabled(monitor.chargeLimiter.isHelperBusy)
                }

                HStack(spacing: 10) {
                    Button(L10n.tr("Probe SMC Keys (Read-Only)")) {
                        Task {
                            let caps = await monitor.chargeLimiter.probeHelperAsync(privileged: false)
                            smcProbeOutput = caps.summary
                        }
                    }
                    Button(L10n.tr("Probe SMC Keys (Root)")) {
                        Task {
                            let caps = await monitor.chargeLimiter.probeHelperAsync(privileged: true)
                            smcProbeOutput = caps.summary
                        }
                    }
                    if monitor.chargeLimiter.isHelperBusy {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                    Button(L10n.tr("Emergency Reset SMC Charging")) {
                        Task {
                            let res = await monitor.chargeLimiter.emergencyResetSMCAsync(privileged: true)
                            smcProbeOutput = res.message
                        }
                    }
                    .tint(.red)
                }
                .disabled(monitor.chargeLimiter.isHelperBusy)

                if let out = smcProbeOutput {
                    Text(out)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 5: About

    private var aboutTab: some View {
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let versionString = "v\(updateService.currentVersion.description) (\(buildNumber))"
        #if arch(arm64)
        let archString = "arm64"
        #elseif arch(x86_64)
        let archString = "x86_64"
        #else
        let archString = "unknown"
        #endif
        let releasesURL = UpdateChecker.repositoryURL.appendingPathComponent("releases")
        let issuesURL = UpdateChecker.repositoryURL.appendingPathComponent("issues")
        let securityURL = UpdateChecker.repositoryURL.appendingPathComponent("blob/main/SECURITY.md")
        let licenseURL = UpdateChecker.repositoryURL.appendingPathComponent("blob/main/LICENSE")

        return Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 14) {
                        if let appIcon = NSApp.applicationIconImage {
                            Image(nsImage: appIcon)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 60, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        } else {
                            Image(systemName: "bolt.circle.fill")
                                .font(.system(size: 52))
                                .foregroundStyle(Color.accentColor)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text("VoltScope")
                                    .font(.title2.weight(.semibold))
                                StatusBadge(text: versionString, color: .accentColor)
                                StatusBadge(text: L10n.tr("Local Only"), color: .green)
                            }
                            Text(L10n.tr("USB-PD, MagSafe 3, cable & battery bench instrument for macOS."))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text(L10n.tr("Native Swift 6 · MIT License · Zero Telemetry"))
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                    }

                    Divider()

                    HStack(spacing: 10) {
                        Button(L10n.tr("Check for Updates…")) {
                            updateService.checkForUpdates()
                        }
                        .controlSize(.small)
                        .disabled(!updateService.canCheckForUpdates)

                        Spacer()

                        if let checked = updateService.lastCheckedAt {
                            Text(L10n.tr("Checked %@", checked.formatted(date: .abbreviated, time: .shortened)))
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section(L10n.tr("Developer")) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Angus AY")
                            .fontWeight(.medium)
                        Text(L10n.tr("Built independently for accurate Mac charging diagnostics."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let siteURL = URL(string: "https://www.angusay.org") {
                        Link(L10n.tr("Website"), destination: siteURL)
                            .font(.callout)
                    }
                    if let supportURL = URL(string: "https://www.angusay.org/support-me") {
                        Link(L10n.tr("Support"), destination: supportURL)
                            .font(.callout)
                    }
                }
                .padding(.vertical, 2)
            }

            Section(L10n.tr("Links")) {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    aboutLinkTile(title: L10n.tr("Project Page"), subtitle: "voltscope.angusay.org", systemImage: "globe", url: UpdateChecker.websiteURL)
                    aboutLinkTile(title: L10n.tr("Source Code"), subtitle: "github.com/AngusAY/VoltScope", systemImage: "chevron.left.forwardslash.chevron.right", url: UpdateChecker.repositoryURL)
                    aboutLinkTile(title: L10n.tr("Releases"), subtitle: L10n.tr("Changelog & checksums"), systemImage: "shippingbox", url: releasesURL)
                    aboutLinkTile(title: L10n.tr("Report Issue"), subtitle: L10n.tr("Bugs & feature requests"), systemImage: "exclamationmark.bubble", url: issuesURL)
                    aboutLinkTile(title: L10n.tr("Security Policy"), subtitle: "SECURITY.md", systemImage: "lock.shield", url: securityURL)
                    aboutLinkTile(title: L10n.tr("MIT License"), subtitle: "LICENSE", systemImage: "doc.text", url: licenseURL)
                }
                .padding(.vertical, 2)
            }

            Section(L10n.tr("This Mac & Diagnostics")) {
                LabeledContent(L10n.tr("Mac Model")) {
                    Text("\(monitor.snapshot.macProfile.displayName) (\(monitor.snapshot.macModel))")
                        .font(.system(.body, design: .monospaced))
                }
                LabeledContent(L10n.tr("macOS & Arch")) {
                    Text("\(ProcessInfo.processInfo.operatingSystemVersionString) · \(archString)")
                        .font(.system(.caption, design: .monospaced))
                }
                LabeledContent(L10n.tr("AppleSMC Sensors")) {
                    StatusBadge(
                        text: monitor.snapshot.smcSensors.available ? L10n.tr("Active") : L10n.tr("Unavailable"),
                        color: monitor.snapshot.smcSensors.available ? .green : .secondary
                    )
                }
                LabeledContent(L10n.tr("Local Storage")) {
                    Text(L10n.tr("%d profiles · %d history days", monitor.savedProfiles.count, monitor.batteryHistory.count))
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()
                }
                HStack(spacing: 8) {
                    Text(L10n.tr("Stored locally in Application Support."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.tr("Copy Diagnostics")) {
                        let info = """
                        VoltScope: v\(updateService.currentVersion.description) (build \(buildNumber), \(archString))
                        Mac: \(monitor.snapshot.macProfile.displayName) (\(monitor.snapshot.macModel))
                        macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
                        AppleSMC: \(monitor.snapshot.smcSensors.available ? "Active" : "Unavailable")
                        Saved Profiles: \(monitor.savedProfiles.count)
                        """
                        AlertAndLaunchManager.shared.copyToClipboard(info)
                        monitor.showToast(L10n.tr("Copied diagnostics to clipboard"))
                    }
                    .controlSize(.small)
                    Button(L10n.tr("Reveal Data Folder")) {
                        NSWorkspace.shared.open(ChargerProfileStore.defaultDirectory())
                    }
                    .controlSize(.small)
                }
            }

            Section(L10n.tr("Privacy")) {
                Text(L10n.tr("All hardware telemetry runs locally via read-only macOS IOKit APIs with zero sudo and zero analytics. Update checks only contact api.github.com when triggered or enabled in Settings → General, and hardware charge limiting stays off until opted in under Settings → Charge Limiter."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func aboutLinkTile(title: String, subtitle: String, systemImage: String, url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }
}
