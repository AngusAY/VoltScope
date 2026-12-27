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
    @AppStorage("useCustomTargetWatts") private var useCustomTargetWatts: Bool = false
    @AppStorage("customTargetWattsValue") private var customTargetWattsValue: Int = 96
    @AppStorage("chargeLimiterOptIn") private var optInLimiter: Bool = false
    @AppStorage("restoreNormalOnQuit") private var restoreOnQuit: Bool = true
    @AppStorage("heatProtectionEnabled") private var heatProtectionEnabled: Bool = false
    @AppStorage("heatProtectionTempC") private var heatProtectionTempC: Int = 40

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
        TabView {
            menuBarTab
                .tabItem { Label("Menu Bar", systemImage: "menubar.rectangle") }

            popoverTab
                .tabItem { Label("Popover", systemImage: "rectangle.grid.1x2") }

            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }

            chargeLimiterTab
                .tabItem { Label("Charge Limiter", systemImage: "bolt.shield") }

            aboutTab
                .tabItem { Label("About", systemImage: "info.circle") }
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
            Section("Live Menu Bar Preview & Presets") {
                HStack(spacing: 12) {
                    Text(cfg.separateBatteryProfile ? (editingBatteryProfile ? "Battery Preview" : "AC Preview") : "Live Preview")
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
                    Text("Presets:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Standard") { applyPreset(.standard) }
                    Button("Stacked") { applyPreset(.compactStacked) }
                    Button("Live Graph") { applyPreset(.benchOscilloscope) }
                    Button("Radial Dial") { applyPreset(.radialDial) }
                    Button("Detailed") { applyPreset(.proBench) }
                    Button("Pill Only") { applyPreset(.minimalGauge) }
                }
                .controlSize(.small)

                Toggle("Use Separate Layout on AC Power vs On Battery", isOn: Binding(
                    get: { cfg.separateBatteryProfile },
                    set: { enabled in
                        updateMenuBar { $0.separateBatteryProfile = enabled }
                        if !enabled { editingBatteryProfile = false }
                    }
                ))

                if cfg.separateBatteryProfile {
                    Picker("Editing Profile", selection: $editingBatteryProfile) {
                        Text("On AC Power").tag(false)
                        Text("On Battery").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }

            Section("Visual Gauge & Typography") {
                Picker("Icon Style", selection: Binding(
                    get: { profile.iconStyle },
                    set: { val in updateActiveProfile { $0.iconStyle = val } }
                )) {
                    ForEach(MenuBarIconStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }

                if profile.iconStyle != .none {
                    Picker("Icon Placement", selection: Binding(
                        get: { profile.iconPosition },
                        set: { val in updateActiveProfile { $0.iconPosition = val } }
                    )) {
                        ForEach(MenuBarIconPosition.allCases) { pos in
                            Text(pos.label).tag(pos)
                        }
                    }
                }

                Picker("Text Layout", selection: Binding(
                    get: { profile.layoutStyle },
                    set: { val in updateActiveProfile { $0.layoutStyle = val } }
                )) {
                    ForEach(MenuBarLayoutStyle.allCases) { layout in
                        Text(layout.label).tag(layout)
                    }
                }

                Picker("Power Readout Mode", selection: Binding(
                    get: { profile.powerMode },
                    set: { val in updateActiveProfile { $0.powerMode = val } }
                )) {
                    ForEach(MenuBarPowerMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                Picker("Wattage Precision", selection: Binding(
                    get: { profile.wattsDecimals },
                    set: { val in updateActiveProfile { $0.wattsDecimals = val } }
                )) {
                    Text("Whole Watts (e.g. 59W)").tag(0)
                    Text("One Decimal (e.g. 58.7W)").tag(1)
                }

                Picker("Separator", selection: Binding(
                    get: { profile.separator },
                    set: { val in updateActiveProfile { $0.separator = val } }
                )) {
                    ForEach(MenuBarSeparator.allCases) { sep in
                        Text(sep.label).tag(sep)
                    }
                }

                HStack {
                    Picker("Font Size", selection: Binding(
                        get: { profile.fontSize },
                        set: { val in updateActiveProfile { $0.fontSize = val } }
                    )) {
                        ForEach(MenuBarFontSize.allCases) { sz in
                            Text(sz.label).tag(sz)
                        }
                    }
                    Picker("Weight", selection: Binding(
                        get: { profile.fontWeight },
                        set: { val in updateActiveProfile { $0.fontWeight = val } }
                    )) {
                        ForEach(MenuBarFontWeight.allCases) { w in
                            Text(w.label).tag(w)
                        }
                    }
                }

                Picker("Color Mode", selection: Binding(
                    get: { profile.colorMode },
                    set: { val in updateActiveProfile { $0.colorMode = val } }
                )) {
                    ForEach(MenuBarColorMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                Toggle("Monospaced Digits", isOn: Binding(
                    get: { profile.monospacedFont },
                    set: { val in updateActiveProfile { $0.monospacedFont = val } }
                ))
            }

            Section("Displayed Metrics & Order") {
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
            Section("Popover Geometry & Density") {
                Picker("Popover Width", selection: Binding(
                    get: { pop.width },
                    set: { val in updateMenuBar { $0.popover.width = val } }
                )) {
                    ForEach(PopoverWidthOption.allCases) { w in
                        Text(w.label).tag(w)
                    }
                }

                Picker("Spacing Density", selection: Binding(
                    get: { pop.density },
                    set: { val in updateMenuBar { $0.popover.density = val } }
                )) {
                    ForEach(PopoverDensity.allCases) { d in
                        Text(d.label).tag(d)
                    }
                }

                Picker("Max Scroll Height", selection: Binding(
                    get: { pop.maxBodyHeight },
                    set: { val in updateMenuBar { $0.popover.maxBodyHeight = val } }
                )) {
                    Text("Short (340 pt)").tag(340)
                    Text("Standard (460 pt)").tag(460)
                    Text("Tall (580 pt)").tag(580)
                }

                Stepper(value: Binding(
                    get: { pop.topProcessCount },
                    set: { val in updateMenuBar { $0.popover.topProcessCount = val } }
                ), in: 2...8) {
                    LabeledContent("Top Processes Shown") {
                        Text("\(pop.topProcessCount) processes")
                            .font(.system(.body, design: .monospaced))
                            .monospacedDigit()
                    }
                }
            }

            Section("Hero Header") {
                Picker("Primary Hero Readout", selection: Binding(
                    get: { pop.heroMetric },
                    set: { val in updateMenuBar { $0.popover.heroMetric = val } }
                )) {
                    ForEach(PopoverHeroMetric.allCases) { m in
                        Text(m.label).tag(m)
                    }
                }

                Toggle("Show Circular Battery SoC Ring", isOn: Binding(
                    get: { pop.showHeroRing },
                    set: { val in updateMenuBar { $0.popover.showHeroRing = val } }
                ))
                Toggle("Show Charger Grade Badge (When Plugged In)", isOn: Binding(
                    get: { pop.showHeroGradeBadge },
                    set: { val in updateMenuBar { $0.popover.showHeroGradeBadge = val } }
                ))
                Toggle("Compact Single-Row Hero Header", isOn: Binding(
                    get: { pop.compactHeroHeader },
                    set: { val in updateMenuBar { $0.popover.compactHeroHeader = val } }
                ))
            }

            Section("Visible Sections & Display Order") {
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
                    Text("Tip: You can also customize popover sections directly via the slider icon in the popover footer.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset Defaults") {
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
            Section("Polling & Startup") {
                Picker("Telemetry Polling Interval", selection: Binding(
                    get: { monitor.pollingIntervalSeconds },
                    set: { monitor.pollingIntervalSeconds = $0 }
                )) {
                    Text("1.0 second (Fast)").tag(1.0)
                    Text("2.0 seconds (Balanced)").tag(2.0)
                    Text("5.0 seconds (Low Overhead)").tag(5.0)
                }

                Toggle("Launch VoltScope at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        launchError = AlertAndLaunchManager.shared.setLaunchAtLogin(newValue)
                    }
                if let err = launchError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Software Updates") {
                LabeledContent("Installed Version") {
                    Text("v\(updateService.currentVersion.description)")
                        .font(.system(.body, design: .monospaced))
                }

                Toggle("Automatically Check for Updates Daily", isOn: $updateService.autoCheckEnabled)

                HStack(spacing: 10) {
                    Button(updateService.isChecking ? "Checking…" : "Check for Updates") {
                        updateService.checkForUpdates(userInitiated: true)
                    }
                    .disabled(updateService.isChecking)

                    if updateService.isChecking {
                        ProgressView().controlSize(.small)
                    } else if case let .updateAvailable(release) = updateService.state {
                        Button("Download v\(release.version.description)") {
                            updateService.openDownload(release)
                        }
                        .buttonStyle(.borderedProminent)
                    } else if case .upToDate = updateService.state {
                        Text("Up to date")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if case let .error(msg) = updateService.state {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                if let checked = updateService.lastCheckedAt {
                    Text("Last checked: \(checked.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("Update checks are opt-in and only query GitHub Releases (api.github.com) when triggered or enabled.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Mac Power Target & Scoring Calibration") {
                LabeledContent("Detected Mac Profile") {
                    Text("\(monitor.snapshot.macProfile.displayName) (\(monitor.snapshot.macProfile.modelIdentifier))")
                        .font(.system(.body, design: .monospaced))
                }
                Toggle("Override Fast-Charge Target Wattage", isOn: $useCustomTargetWatts)
                    .onChange(of: useCustomTargetWatts) { _, enabled in
                        monitor.customTargetWatts = enabled ? customTargetWattsValue : nil
                    }
                if useCustomTargetWatts {
                    Stepper(value: $customTargetWattsValue, in: 20...240, step: 5) {
                        LabeledContent("Custom Target Wattage") {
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

            Section("Alerts, Energy Cost & Privacy") {
                Toggle("Notify at 80% Charge (Read-Only Reminder)", isOn: $enable80Reminder)
                Toggle("Notify at 20% Low Battery", isOn: $enable20Reminder)
                Toggle("Redact Serial Numbers & UUIDs on Export", isOn: Binding(
                    get: { monitor.redactSerialsOnExport },
                    set: { monitor.redactSerialsOnExport = $0 }
                ))

                HStack {
                    Text("Electricity Rate")
                    Spacer()
                    Picker("Currency", selection: Binding(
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
            Section("Active Hardware Charge Limiter (Opt-In · AppleSMC)") {
                Toggle("Enable Active Charge Limiter Controls", isOn: $optInLimiter)
                    .onChange(of: optInLimiter) { _, enabled in
                        monitor.chargeLimiter.isOptInEnabled = enabled
                        if !enabled {
                            monitor.chargeLimiter.mode = .off
                        }
                    }
                Toggle("Restore Normal SMC Charging on Quit", isOn: $restoreOnQuit)
                    .onChange(of: restoreOnQuit) { _, val in
                        monitor.chargeLimiter.restoreNormalOnQuit = val
                    }
                    .disabled(!optInLimiter)

                LabeledContent("Privileged Background Daemon") {
                    HStack(spacing: 8) {
                        Text(monitor.chargeLimiter.daemonStatusText)
                            .font(.caption)
                            .foregroundStyle(monitor.chargeLimiter.isDaemonEnabled ? .green : .secondary)
                        if monitor.chargeLimiter.isDaemonEnabled {
                            Button("Remove Helper") {
                                daemonError = monitor.chargeLimiter.setDaemonInstalled(false)
                            }
                            .controlSize(.small)
                        } else {
                            Button("Enable Background Helper") {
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
                    Toggle("Heat Protection (Pause Charging When Hot)", isOn: $heatProtectionEnabled)
                        .onChange(of: heatProtectionEnabled) { _, val in
                            monitor.chargeLimiter.heatProtection.enabled = val
                        }
                        .disabled(!optInLimiter)
                    HelpPopoverButton(term: .heatProtection)
                }
                if !optInLimiter {
                    Text("Enable Active Charge Limiter Controls above to use Heat Protection, MagSafe LED, and SMC daemon controls.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if heatProtectionEnabled && optInLimiter {
                    Stepper(value: $heatProtectionTempC, in: 35...46, step: 1) {
                        LabeledContent("Pause Threshold") {
                            Text("\(heatProtectionTempC) °C (resumes ≤ \(heatProtectionTempC - 4) °C)")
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
                    Picker("MagSafe 3 LED Mode (ACLC)", selection: Binding(
                        get: { monitor.chargeLimiter.magSafeLEDMode },
                        set: { newLED in
                            Task {
                                let res = await monitor.chargeLimiter.setMagSafeLEDAsync(newLED, privileged: true)
                                smcProbeOutput = res.message
                            }
                        }
                    )) {
                        Text("System Auto (0x01)").tag(AppleSMCClient.MagSafeLEDMode.auto)
                        Text("Force Green (0x03)").tag(AppleSMCClient.MagSafeLEDMode.green)
                        Text("Force Amber (0x04)").tag(AppleSMCClient.MagSafeLEDMode.amber)
                        Text("Off (0x00)").tag(AppleSMCClient.MagSafeLEDMode.off)
                    }
                    .disabled(monitor.chargeLimiter.isHelperBusy)
                }

                HStack(spacing: 10) {
                    Button("Probe SMC Keys (Read-Only)") {
                        Task {
                            let caps = await monitor.chargeLimiter.probeHelperAsync(privileged: false)
                            smcProbeOutput = caps.summary
                        }
                    }
                    Button("Probe SMC Keys (Root)") {
                        Task {
                            let caps = await monitor.chargeLimiter.probeHelperAsync(privileged: true)
                            smcProbeOutput = caps.summary
                        }
                    }
                    if monitor.chargeLimiter.isHelperBusy {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                    Button("Emergency Reset SMC Charging") {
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
                                StatusBadge(text: "Local Only", color: .green)
                            }
                            Text("USB-PD, MagSafe 3, cable & battery bench instrument for macOS.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text("Native Swift 6 · MIT License · Zero Telemetry")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                    }

                    Divider()

                    HStack(spacing: 10) {
                        Button(updateService.isChecking ? "Checking…" : "Check for Updates") {
                            updateService.checkForUpdates(userInitiated: true)
                        }
                        .controlSize(.small)
                        .disabled(updateService.isChecking)

                        if updateService.isChecking {
                            ProgressView().controlSize(.small)
                        } else if case let .updateAvailable(release) = updateService.state {
                            Button("Download v\(release.version.description)") {
                                updateService.openDownload(release)
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)
                        } else if case .upToDate = updateService.state {
                            Label("Up to date", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        } else if case let .error(msg) = updateService.state {
                            Label(msg, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }

                        Spacer()

                        if let checked = updateService.lastCheckedAt {
                            Text("Checked \(checked.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Links") {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    aboutLinkTile(title: "Project Page", subtitle: "voltscope.angusay.org", systemImage: "globe", url: UpdateChecker.websiteURL)
                    aboutLinkTile(title: "Source Code", subtitle: "github.com/AngusAY/VoltScope", systemImage: "chevron.left.forwardslash.chevron.right", url: UpdateChecker.repositoryURL)
                    aboutLinkTile(title: "Releases", subtitle: "Changelog & checksums", systemImage: "shippingbox", url: releasesURL)
                    aboutLinkTile(title: "Report Issue", subtitle: "Bugs & feature requests", systemImage: "exclamationmark.bubble", url: issuesURL)
                    aboutLinkTile(title: "Security Policy", subtitle: "SECURITY.md", systemImage: "lock.shield", url: securityURL)
                    aboutLinkTile(title: "MIT License", subtitle: "LICENSE", systemImage: "doc.text", url: licenseURL)
                }
                .padding(.vertical, 2)
            }

            Section("Developer") {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Angus AY")
                            .fontWeight(.medium)
                        Text("Built independently for accurate Mac charging diagnostics.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let siteURL = URL(string: "https://www.angusay.org") {
                        Link("Website", destination: siteURL)
                            .font(.callout)
                    }
                    if let supportURL = URL(string: "https://www.angusay.org/support-me") {
                        Link("Support", destination: supportURL)
                            .font(.callout)
                    }
                }
                .padding(.vertical, 2)
            }

            Section("This Mac & Diagnostics") {
                LabeledContent("Mac Model") {
                    Text("\(monitor.snapshot.macProfile.displayName) (\(monitor.snapshot.macModel))")
                        .font(.system(.body, design: .monospaced))
                }
                LabeledContent("macOS & Arch") {
                    Text("\(ProcessInfo.processInfo.operatingSystemVersionString) · \(archString)")
                        .font(.system(.caption, design: .monospaced))
                }
                LabeledContent("AppleSMC Sensors") {
                    StatusBadge(
                        text: monitor.snapshot.smcSensors.available ? "Active" : "Unavailable",
                        color: monitor.snapshot.smcSensors.available ? .green : .secondary
                    )
                }
                LabeledContent("Local Storage") {
                    Text("\(monitor.savedProfiles.count) profiles · \(monitor.batteryHistory.count) history days")
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()
                }
                HStack(spacing: 8) {
                    Text("Stored locally in Application Support.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy Diagnostics") {
                        let info = """
                        VoltScope: v\(updateService.currentVersion.description) (build \(buildNumber), \(archString))
                        Mac: \(monitor.snapshot.macProfile.displayName) (\(monitor.snapshot.macModel))
                        macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
                        AppleSMC: \(monitor.snapshot.smcSensors.available ? "Active" : "Unavailable")
                        Saved Profiles: \(monitor.savedProfiles.count)
                        """
                        AlertAndLaunchManager.shared.copyToClipboard(info)
                        monitor.showToast("Copied diagnostics to clipboard")
                    }
                    .controlSize(.small)
                    Button("Reveal Data Folder") {
                        NSWorkspace.shared.open(ChargerProfileStore.defaultDirectory())
                    }
                    .controlSize(.small)
                }
            }

            Section("Privacy") {
                Text("All hardware telemetry runs locally via read-only macOS IOKit APIs with zero sudo and zero analytics. Update checks only contact api.github.com when triggered or enabled in Settings → General, and hardware charge limiting stays off until opted in under Settings → Charge Limiter.")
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
