import AppKit
import ChargerCore
import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case pdos = "Power Profiles"
    case telemetry = "Live Telemetry"
    case cables = "Cables & Ports"
    case battery = "Battery Health"
    case lab = "Tools & Logs"
    case library = "Saved Chargers"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .pdos: return "list.bullet.rectangle"
        case .telemetry: return "waveform.path.ecg"
        case .cables: return "cable.connector"
        case .battery: return "battery.75percent"
        case .lab: return "wrench.and.screwdriver"
        case .library: return "archivebox"
        }
    }

    var shortcutKey: KeyEquivalent {
        switch self {
        case .overview: return "1"
        case .pdos: return "2"
        case .telemetry: return "3"
        case .cables: return "4"
        case .battery: return "5"
        case .lab: return "6"
        case .library: return "7"
        }
    }
}

@MainActor
final class VoltScopeAppDelegate: NSObject, NSApplicationDelegate {
    weak var monitor: PowerTelemetryMonitor?
    var onLaunch: (() -> Void)?
    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        onLaunch?()
    }

    func installWakeObserverIfNeeded() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.monitor?.handleSystemWake()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
        guard let monitor else { return }
        if monitor.chargeLimiter.isOptInEnabled
            && monitor.chargeLimiter.restoreNormalOnQuit
            && monitor.chargeLimiter.hasActiveHardwareOverride {
            monitor.chargeLimiter.emergencyResetOnTerminate()
        }
        monitor.stop()
    }
}

@main
struct VoltScopeApp: App {
    @NSApplicationDelegateAdaptor(VoltScopeAppDelegate.self) private var appDelegate
    @State private var monitor = PowerTelemetryMonitor()
    @State private var updateService = UpdateService()
    @State private var selectedSection: SidebarSection = .overview
    @State private var isMainWindowVisible: Bool = false
    @State private var isMenuBarPopoverVisible: Bool = false
    @AppStorage(MenuBarConfig.storageKey) private var menuBarConfigJSON: String = ""
    @AppStorage(MenuBarConfig.legacyFormatKey) private var legacyMenuBarFormat: String = "wattsAndSoc"

    private var menuBarConfig: MenuBarConfig {
        MenuBarConfig.decode(from: menuBarConfigJSON, legacyFormat: legacyMenuBarFormat)
    }

    private func bootstrapMonitorIfNeeded() {
        appDelegate.monitor = monitor
        VoltScopeIntentBridge.shared.monitor = monitor
        appDelegate.installWakeObserverIfNeeded()
        if monitor.onSnapshotUpdated == nil {
            monitor.onSnapshotUpdated = { snap, intel in
                let defaults = UserDefaults.standard
                let rem80 = defaults.bool(forKey: "enable80Reminder")
                let rem20 = defaults.bool(forKey: "enable20Reminder")
                if rem80 && snap.isExternalConnected && snap.battery.socMacOS >= 80 {
                    AlertAndLaunchManager.shared.postAlertIfAllowed(
                        key: "soc80",
                        title: "Battery Reached \(snap.battery.socMacOS)%",
                        body: "Unplug or pause charging to reduce lithium-ion wear.",
                        cooldownSec: 1800
                    )
                }
                if rem20 && !snap.isExternalConnected && snap.battery.socMacOS <= 20 {
                    AlertAndLaunchManager.shared.postAlertIfAllowed(
                        key: "soc20",
                        title: "Low Battery (\(snap.battery.socMacOS)%)",
                        body: "Connect a charger soon to preserve battery health.",
                        cooldownSec: 900
                    )
                }
                if intel.eta.isDrainingWhilePlugged {
                    AlertAndLaunchManager.shared.postAlertIfAllowed(
                        key: "drainingPlugged",
                        title: "Battery Draining While Plugged In",
                        body: intel.bottleneck.detail,
                        cooldownSec: 600
                    )
                }
                if defaults.bool(forKey: "enablePowerDropAlert"),
                   snap.isExternalConnected,
                   !snap.isPowerTelemetrySettling {
                    let thresholdW = Double(defaults.object(forKey: "powerDropThresholdWatts") as? Int ?? 30)
                    let ratedW = Double(snap.adapter?.watts ?? 0)
                    if ratedW > thresholdW && snap.isCharging && snap.liveInputWatts > 0.5 && snap.liveInputWatts < thresholdW {
                        AlertAndLaunchManager.shared.postAlertIfAllowed(
                            key: "powerDrop",
                            title: "Charger Power Dropped (\(String(format: "%.0f W", snap.liveInputWatts)))",
                            body: "DC-In fell below your \(Int(thresholdW)) W alert threshold on a \(Int(ratedW)) W adapter (multi-port sharing or loose cable).",
                            cooldownSec: 600
                        )
                    }
                }
                if defaults.bool(forKey: "enableTempAlert") {
                    let tempLimit = Double(defaults.object(forKey: "tempAlertThresholdC") as? Int ?? 40)
                    let peakT = snap.smcSensors.batteryTempsC.max() ?? snap.battery.temperatureC ?? 0
                    if peakT >= tempLimit {
                        AlertAndLaunchManager.shared.postAlertIfAllowed(
                            key: "highTemp",
                            title: String(format: "High Battery Temperature (%.1f °C)", peakT),
                            body: "Battery temperature exceeded your \(Int(tempLimit)) °C threshold.",
                            cooldownSec: 600
                        )
                    }
                }
            }
            AlertAndLaunchManager.shared.requestNotificationPermission()
        }
        monitor.start()
        updateService.performLaunchAutoCheckIfNeeded()
    }

    private func updateForegroundVisibility() {
        monitor.isForegroundUIVisible = isMainWindowVisible || isMenuBarPopoverVisible
    }

    var body: some Scene {
        let _ = {
            if appDelegate.onLaunch == nil {
                appDelegate.onLaunch = { [monitor] in
                    Task { @MainActor in
                        appDelegate.monitor = monitor
                        appDelegate.installWakeObserverIfNeeded()
                        bootstrapMonitorIfNeeded()
                    }
                }
            }
        }()

        Window("VoltScope", id: "main") {
            MainInspectorView(monitor: monitor, updateService: updateService, selectedSection: $selectedSection)
                .frame(minWidth: 980, minHeight: 660)
                .onAppear {
                    isMainWindowVisible = true
                    updateForegroundVisibility()
                    bootstrapMonitorIfNeeded()
                }
                .onDisappear {
                    isMainWindowVisible = false
                    updateForegroundVisibility()
                }
        }
        .defaultSize(width: 1180, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    updateService.checkForUpdates()
                }
                .disabled(!updateService.canCheckForUpdates)
            }

            CommandMenu("Navigate") {
                ForEach(SidebarSection.allCases) { sec in
                    Button(sec.rawValue) {
                        selectedSection = sec
                    }
                    .keyboardShortcut(sec.shortcutKey, modifiers: .command)
                }
                Divider()
                Button("Refresh Now") {
                    monitor.refreshNow()
                    monitor.refreshExtendedNow()
                    monitor.showToast("Telemetry refreshed")
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Run 30s Stress Test") {
                    selectedSection = .telemetry
                    monitor.startStressTest(durationSeconds: 30)
                }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(!monitor.snapshot.isExternalConnected || monitor.isStressTesting)

                Button("Copy Redacted Report") {
                    let md = DiagnosticReportExporter.exportMarkdown(
                        snapshot: monitor.snapshot,
                        score: monitor.score,
                        intelligence: monitor.intelligence,
                        redactSerialNumbers: monitor.redactSerialsOnExport
                    )
                    AlertAndLaunchManager.shared.copyToClipboard(md)
                    monitor.showToast("Copied Markdown report to clipboard")
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarPopoverView(monitor: monitor)
                .onAppear {
                    isMenuBarPopoverVisible = true
                    updateForegroundVisibility()
                    bootstrapMonitorIfNeeded()
                }
                .onDisappear {
                    isMenuBarPopoverVisible = false
                    updateForegroundVisibility()
                }
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(monitor: monitor, updateService: updateService)
        }
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        let recentW = monitor.history.suffix(20).map { pt in
            monitor.snapshot.isExternalConnected ? pt.inputWatts : pt.systemWatts
        }
        MenuBarStatusView(
            config: menuBarConfig,
            snapshot: monitor.snapshot,
            score: monitor.score,
            intelligence: monitor.intelligence,
            powerPolicy: monitor.extended.powerPolicy,
            peakTempC: monitor.batteryHealth.peakBatteryTempC,
            fans: monitor.extended.fans,
            recentWatts: recentW
        )
    }
}

struct MainInspectorView: View {
    let monitor: PowerTelemetryMonitor
    @Bindable var updateService: UpdateService
    @Binding var selectedSection: SidebarSection
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(SidebarSection.allCases, selection: $selectedSection) { section in
                    HStack(spacing: 6) {
                        if section == .battery {
                            HStack(spacing: 7) {
                                LiveBatteryIcon(
                                    soc: monitor.snapshot.battery.socMacOS,
                                    isExternalConnected: monitor.snapshot.isExternalConnected,
                                    isCharging: monitor.snapshot.isCharging,
                                    useSemanticColor: true,
                                    width: 17,
                                    height: 9.5
                                )
                                Text(section.rawValue)
                            }
                        } else {
                            Label(section.rawValue, systemImage: section.symbol)
                                .symbolRenderingMode(.hierarchical)
                        }
                        Spacer(minLength: 4)
                        sidebarBadge(for: section)
                    }
                    .tag(section)
                }
                .listStyle(.sidebar)

                Divider()
                // Live hardware heartbeat footer
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(monitor.isHistoryPaused ? Color.orange : Color.green)
                            .frame(width: 6, height: 6)
                        Text(monitor.isHistoryPaused ? "Capture Paused" : String(format: "Live · %.1fs", monitor.pollingIntervalSeconds))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if monitor.snapshot.smcSensors.available {
                            Text("SMC")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                        }
                    }
                    Text(monitor.snapshot.macProfile.displayName)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 260)
        } detail: {
            ZStack(alignment: .bottom) {
                Group {
                    switch selectedSection {
                    case .overview:
                        OverviewScoreView(monitor: monitor, onNavigate: { selectedSection = $0 })
                    case .pdos:
                        PDOCapabilitiesView(monitor: monitor)
                    case .telemetry:
                        LiveTelemetryView(monitor: monitor)
                    case .cables:
                        CablesPortsView(monitor: monitor)
                    case .battery:
                        BatteryDeepHealthView(monitor: monitor)
                    case .lab:
                        DiagnosticLabTimelineView(monitor: monitor)
                    case .library:
                        ChargerLibraryCompareView(monitor: monitor)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))

                if let toast = monitor.toastMessage {
                    ToastBanner(message: toast)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: monitor.toastMessage)
            .navigationTitle(selectedSection.rawValue)
            .navigationSubtitle(
                monitor.snapshot.isExternalConnected
                    ? "\(monitor.snapshot.adapter?.displayTitle ?? "External Power") · Grade \(monitor.score.grade.rawValue) (\(monitor.score.totalScore)/100)"
                    : "On Battery · \(monitor.snapshot.battery.socMacOS)% SoC"
            )
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        monitor.refreshNow()
                        monitor.refreshExtendedNow()
                        monitor.showToast("Telemetry refreshed")
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .help("Refresh Now (⌘R)")

                    Button {
                        selectedSection = .telemetry
                        monitor.startStressTest(durationSeconds: 30)
                    } label: {
                        Label("Stress Test", systemImage: "waveform.path.ecg")
                    }
                    .disabled(!monitor.snapshot.isExternalConnected || monitor.isStressTesting)
                    .help("Run 30s Load Stress Test (⌘T)")

                    Button {
                        let md = DiagnosticReportExporter.exportMarkdown(
                            snapshot: monitor.snapshot,
                            score: monitor.score,
                            intelligence: monitor.intelligence,
                            redactSerialNumbers: monitor.redactSerialsOnExport
                        )
                        AlertAndLaunchManager.shared.copyToClipboard(md)
                        monitor.showToast("Copied Markdown report to clipboard")
                    } label: {
                        Label("Copy Report", systemImage: "doc.on.clipboard")
                    }
                    .help("Copy Redacted Markdown Report (⇧⌘C)")

                    Button {
                        NSApp.activate(ignoringOtherApps: true)
                        openSettings()
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .help("Open Settings (⌘,)")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func sidebarBadge(for section: SidebarSection) -> some View {
        switch section {
        case .overview:
            let wText = monitor.snapshot.isExternalConnected
                ? String(format: "%.0fW", monitor.snapshot.liveInputWatts)
                : String(format: "-%.0fW", monitor.snapshot.liveSystemLoadWatts)
            Text(wText)
                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(monitor.snapshot.isExternalConnected ? .green : .orange)
        case .telemetry:
            if monitor.isStressTesting {
                ProgressView()
                    .controlSize(.mini)
            }
        case .cables:
            if monitor.cableAdvice.isBottlenecked {
                Circle().fill(.orange).frame(width: 6, height: 6)
            }
        case .battery:
            Text("\(monitor.snapshot.battery.socMacOS)%")
                .font(.system(.caption2, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(monitor.snapshot.battery.socMacOS <= 20 ? .orange : .secondary)
        case .library:
            if !monitor.savedProfiles.isEmpty {
                Text("\(monitor.savedProfiles.count)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        default:
            EmptyView()
        }
    }
}
