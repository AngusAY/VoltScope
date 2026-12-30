import Foundation
import IOKit.ps
import Observation

public struct TelemetryPoint: Sendable, Identifiable, Hashable {
    public let id: UUID
    public let timestamp: Date
    public let inputWatts: Double
    public let systemWatts: Double
    public let batteryWatts: Double
    public let vbusVolts: Double
    public let ibusAmps: Double
    public let efficiencyPct: Double
    public let socPercent: Int
    public let batteryTempC: Double
    public let maxFanRPM: Double

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        inputWatts: Double,
        systemWatts: Double,
        batteryWatts: Double,
        vbusVolts: Double,
        ibusAmps: Double,
        efficiencyPct: Double,
        socPercent: Int,
        batteryTempC: Double,
        maxFanRPM: Double = 0
    ) {
        self.id = id
        self.timestamp = timestamp
        self.inputWatts = inputWatts
        self.systemWatts = systemWatts
        self.batteryWatts = batteryWatts
        self.vbusVolts = vbusVolts
        self.ibusAmps = ibusAmps
        self.efficiencyPct = efficiencyPct
        self.socPercent = socPercent
        self.batteryTempC = batteryTempC
        self.maxFanRPM = maxFanRPM
    }
}

public enum AccessoryMeterPhase: String, Sendable {
    case idle = "Idle"
    case capturingBaseline = "Capturing Baseline…"
    case readyForDevice = "Ready — Plug In Device"
    case measuringDevice = "Measuring Draw…"
    case completed = "Measured"
}

public enum SplitterTestPhase: String, Sendable {
    case idle = "Idle"
    case baselineCaptured = "Baseline Ready"
    case watching = "Watching 2nd Port…"
    case completed = "Completed"
}

@MainActor
@Observable
public final class PowerTelemetryMonitor {
    public private(set) var snapshot: ChargerSnapshot
    public private(set) var score: ChargerScoreReport
    public private(set) var batteryHealth: BatteryHealthAssessment
    public private(set) var intelligence: ChargingIntelligenceReport
    public private(set) var cableAdvice: CableAdvice
    public private(set) var deviceCompatibility: [DeviceCompatibilityEntry]
    public private(set) var stability: LiveStabilityStats = .empty
    public private(set) var history: [TelemetryPoint] = []
    public private(set) var events: [TelemetryEvent] = []
    public private(set) var savedProfiles: [SavedChargerProfile] = []
    public private(set) var savedSessions: [ChargingSessionRecord] = []
    public private(set) var extended: ExtendedSystemTelemetry = .empty
    public private(set) var batteryHistory: [BatteryHealthHistoryEntry] = []
    public private(set) var estimatedCyclesTo80: Int?
    public private(set) var batteryForecast: BatteryHealthForecast?

    // Live Session Recorder (1-click CSV & Markdown Bench Report)
    public private(set) var isRecordingSession: Bool = false
    public private(set) var recordedPoints: [TelemetryPoint] = []
    public private(set) var recordingStartedAt: Date?

    // Guided Battery Calibration Tracker (persisted across relaunches)
    public var calibrationStep: Int = 0 {
        didSet { UserDefaults.standard.set(calibrationStep, forKey: "batteryCalibrationStep") }
    }

    // Stress Test state
    public private(set) var isStressTesting: Bool = false
    public private(set) var stressProgress: Double = 0
    public private(set) var stressPhaseLabel: String = ""
    public private(set) var stressSamples: [StressTestSample] = []
    public private(set) var lastStressVerdict: StressTestVerdict?

    // Passive Sustained-Load Watch state (5 / 15 min brick thermal-throttling monitor)
    public private(set) var isSustainedWatching: Bool = false
    public private(set) var sustainedWatchProgress: Double = 0
    public private(set) var sustainedWatchTargetMinutes: Int = 5
    public private(set) var sustainedWatchElapsedSec: Double = 0
    public private(set) var lastSustainedVerdict: SustainedWatchVerdict?

    // Session-scoped baseline counters (so boot-cumulative faults don't taint a newly attached charger)
    public private(set) var sessionBaseline: SessionBaselineCounters?

    // Telemetry capture controls & toast feedback
    public var isHistoryPaused: Bool = false
    public private(set) var toastMessage: String?
    private var toastTask: Task<Void, Never>?

    // Cable A/B & Flip Test state
    public var cableASample: CableCaptureSample?
    public var cableBSample: CableCaptureSample?
    public var flipSideASample: CableCaptureSample?
    public var flipSideBSample: CableCaptureSample?

    // Custom user devices for Compatibility Matrix
    public private(set) var customDevices: [CustomDeviceSpec] = []

    // Tool 1: USB Accessory Power Meter (ΔW)
    public private(set) var accessoryMeterPhase: AccessoryMeterPhase = .idle
    public private(set) var accessoryMeterProgress: Double = 0
    public private(set) var accessoryBaselineMeanW: Double?
    public private(set) var accessoryBaselineNoiseW: Double?
    public private(set) var accessoryLiveDeltaW: Double?
    public private(set) var lastAccessoryReading: AccessoryPowerReading?

    // Tool 3: Multi-Port Charger Splitter Test
    public private(set) var splitterPhase: SplitterTestPhase = .idle
    public private(set) var splitterBaselineWatts: Double?
    public private(set) var splitterProgress: Double = 0
    public private(set) var lastSplitterVerdict: MultiPortSplitterVerdict?

    // Tool 4: Port-by-Port MacBook Health Sweep
    public private(set) var portSweepEntries: [PortSweepEntry] = []
    public private(set) var portSweepReport: PortSweepReport?

    // Tool 5: Charging Curve Recorder (SoC% vs Watts & Temp)
    public private(set) var isRecordingCurve: Bool = false
    public private(set) var chargingCurvePoints: [ChargingCurvePoint] = []
    public private(set) var chargingCurveSummary: ChargingCurveSummary?

    // Charge Limiter
    public let chargeLimiter: ChargeLimiterController

    // User preferences & alert hook
    public var onSnapshotUpdated: ((ChargerSnapshot, ChargingIntelligenceReport) -> Void)?
    public var customTargetWatts: Int? {
        didSet { refreshNow() }
    }
    public var electricityRatePerKWh: Double = 0.18 {
        didSet { UserDefaults.standard.set(electricityRatePerKWh, forKey: "electricityRatePerKWh") }
    }
    public var currencySymbol: String = "$" {
        didSet { UserDefaults.standard.set(currencySymbol, forKey: "currencySymbol") }
    }
    public var redactSerialsOnExport: Bool = true {
        didSet { UserDefaults.standard.set(redactSerialsOnExport, forKey: "redactSerialsOnExport") }
    }
    public var pollingIntervalSeconds: Double = 2.0 {
        didSet {
            UserDefaults.standard.set(pollingIntervalSeconds, forKey: "pollingIntervalSeconds")
            restartTimer()
        }
    }

    // Foreground UI visibility flag (reduces background wakeups when main window & popover are closed)
    public var isForegroundUIVisible: Bool = true {
        didSet {
            if isForegroundUIVisible != oldValue {
                restartTimer()
                if isForegroundUIVisible {
                    lastSlowRefresh = nil
                    refreshNow()
                }
            }
        }
    }

    private let reader: IOKitPowerReader
    private let stabilityTracker = LiveStabilityTracker()
    private let intelligenceAnalyzer = ChargingIntelligenceAnalyzer()
    private let eventTracker = SessionEventTracker()
    private let profileStore: ChargerProfileStore
    private let sessionStore: ChargingSessionStore
    private let batteryHistoryStore: BatteryHistoryStore
    private let smcClient: AppleSMCClient
    private let ioReportReader = IOReportPowerReader()
    private var lastPowerLogRefresh: Date?
    private var lastSlowRefresh: Date?
    private var isRefreshingSnapshot = false
    private var isRefreshingPowerLog = false
    private var isRefreshingSlow = false
    private var cachedPowerLog: PowerLogReader.ParsedPowerLog = .init(buckets: [], sleepEvents: [])
    private var cachedPowerPolicy: SystemPowerPolicy = .empty

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private nonisolated(unsafe) var runLoopSource: CFRunLoopSource?
    @ObservationIgnored private var iopsCallbackBox: IOPSCallbackBox?
    @ObservationIgnored private var stressTask: Task<Void, Never>?
    @ObservationIgnored private var accessoryMeterTask: Task<Void, Never>?
    @ObservationIgnored private var splitterTask: Task<Void, Never>?
    private var accessoryBaselineSamplesW: [Double] = []
    private var lastRecordedFingerprint: String?
    private var isStarted: Bool = false

    deinit {
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
        }
    }

    // Sustained Watch accumulators
    private var sustainedWatchStart: Date?
    private var sustainedWatchDurationSec: Double = 300
    private var sustainedStartNegotiatedW: Int = 0
    private var sustainedMinNegotiatedW: Int = 0
    private var sustainedLastNegotiatedW: Int = 0
    private var sustainedPeakLiveW: Double = 0
    private var sustainedMinVbus: Double?
    private var sustainedMaxVbus: Double?
    private var sustainedDropEvents: Int = 0
    private var sustainedStartResets: Int = 0
    private var sustainedStartFaults: Int = 0

    // Active charging session accumulator for session benchmarks (retained across unplug reset!)
    private var activeSessionStart: Date?
    private var activeSessionStartSoc: Int = 0
    private var activeSessionPeakW: Double = 0
    private var activeSessionPeakTempC: Double?
    private var activeSessionWallWh: Double = 0
    private var activeSessionStoredWh: Double = 0
    private var activeSessionWasteWh: Double = 0
    private var activeSessionCost: Double = 0
    private var activeSessionChargerName: String = ""
    private var activeSessionFingerprint: String = ""

    private final class IOPSCallbackBox {
        weak var monitor: PowerTelemetryMonitor?
        init(_ monitor: PowerTelemetryMonitor) { self.monitor = monitor }
    }

    public init(
        reader: IOKitPowerReader = IOKitPowerReader(),
        profileStore: ChargerProfileStore = ChargerProfileStore(),
        sessionStore: ChargingSessionStore = ChargingSessionStore(),
        batteryHistoryStore: BatteryHistoryStore = BatteryHistoryStore(),
        chargeLimiter: ChargeLimiterController = ChargeLimiterController(),
        smcClient: AppleSMCClient = .shared
    ) {
        self.reader = reader
        self.profileStore = profileStore
        self.sessionStore = sessionStore
        self.batteryHistoryStore = batteryHistoryStore
        self.chargeLimiter = chargeLimiter
        self.smcClient = smcClient

        let defaults = UserDefaults.standard
        let initialCustomTarget: Int?
        if defaults.bool(forKey: "useCustomTargetWatts") {
            let saved = defaults.integer(forKey: "customTargetWattsValue")
            initialCustomTarget = (20...240).contains(saved) ? saved : nil
        } else {
            initialCustomTarget = nil
        }
        self.customTargetWatts = initialCustomTarget
        if defaults.object(forKey: "electricityRatePerKWh") != nil {
            self.electricityRatePerKWh = max(0, defaults.double(forKey: "electricityRatePerKWh"))
        }
        if let cur = defaults.string(forKey: "currencySymbol"), !cur.isEmpty {
            self.currencySymbol = cur
        }
        if defaults.object(forKey: "redactSerialsOnExport") != nil {
            self.redactSerialsOnExport = defaults.bool(forKey: "redactSerialsOnExport")
        }
        if defaults.object(forKey: "batteryCalibrationStep") != nil {
            self.calibrationStep = min(4, max(0, defaults.integer(forKey: "batteryCalibrationStep")))
        }
        if defaults.object(forKey: "pollingIntervalSeconds") != nil {
            let savedPoll = defaults.double(forKey: "pollingIntervalSeconds")
            if (0.5...10.0).contains(savedPoll) {
                self.pollingIntervalSeconds = savedPoll
            }
        }
        if defaults.object(forKey: "chargeLimiterOptIn") != nil {
            chargeLimiter.isOptInEnabled = defaults.bool(forKey: "chargeLimiterOptIn")
        }
        if defaults.object(forKey: "restoreNormalOnQuit") != nil {
            chargeLimiter.restoreNormalOnQuit = defaults.bool(forKey: "restoreNormalOnQuit")
        }
        let hpEnabled = defaults.bool(forKey: "heatProtectionEnabled")
        let hpTempRaw = defaults.integer(forKey: "heatProtectionTempC")
        let hpTemp = (35...46).contains(hpTempRaw) ? hpTempRaw : 40
        chargeLimiter.heatProtection = HeatProtectionConfig(
            enabled: hpEnabled,
            pauseTempC: Double(hpTemp),
            resumeTempC: Double(hpTemp - 4)
        )

        let initial = reader.readSnapshot(customTargetWatts: initialCustomTarget)
        self.snapshot = initial
        let initBaseline = initial.isExternalConnected ? SessionBaselineCounters.capture(from: initial) : nil
        self.sessionBaseline = initBaseline
        chargeLimiter.reconcileWithHardware(snapshot: initial)
        self.score = ChargerScorer.evaluate(snapshot: initial, sessionBaseline: initBaseline)
        self.batteryHealth = BatteryHealthAnalyzer.analyze(snapshot: initial)
        self.intelligence = intelligenceAnalyzer.analyze(snapshot: initial)
        self.cableAdvice = CablePortAdvisor.analyze(snapshot: initial, cableEMarkers: [])
        let loadedCustom = CustomDeviceStore.load()
        self.customDevices = loadedCustom
        self.deviceCompatibility = DeviceCompatibilityMatrix.evaluate(
            pdos: initial.activePortController?.decodedPDOs ?? [],
            negotiatedWatts: Double(initial.adapter?.watts ?? 0),
            customDevices: loadedCustom
        )
        self.savedProfiles = profileStore.profiles
        self.savedSessions = sessionStore.sessions
        self.batteryHistory = batteryHistoryStore.entries
        self.estimatedCyclesTo80 = batteryHistoryStore.estimatedCyclesTo80Percent(
            currentCycleCount: initial.battery.cycleCount,
            currentHealthPercent: initial.battery.healthPercent
        )
        // Seed initial telemetry point immediately so charts never appear empty on launch
        let initPoint = TelemetryPoint(
            timestamp: initial.timestamp,
            inputWatts: initial.liveInputWatts,
            systemWatts: initial.liveSystemLoadWatts,
            batteryWatts: initial.liveBatteryWatts,
            vbusVolts: initial.liveVbusVolts ?? 0,
            ibusAmps: initial.liveIbusAmps ?? 0,
            efficiencyPct: initial.telemetry.chargerEfficiencyPct ?? 0,
            socPercent: initial.battery.socMacOS,
            batteryTempC: self.batteryHealth.peakBatteryTempC ?? initial.battery.temperatureC ?? 0
        )
        self.history = [initPoint]
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        setupIOPSNotification()
        restartTimer()
        refreshNow()
    }

    public func stop() {
        isStarted = false
        timer?.invalidate()
        timer = nil
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            runLoopSource = nil
        }
        iopsCallbackBox = nil
        stressTask?.cancel()
        accessoryMeterTask?.cancel()
        splitterTask?.cancel()
        toastTask?.cancel()
    }

    public func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    public func clearHistory() {
        history.removeAll()
    }

    /// Triggers a non-blocking hardware snapshot read off the main thread (coalesces overlapping polls).
    /// Immediately recomputes all localized diagnostic reports from the current snapshot
    /// when the user switches languages at runtime.
    public func recomputeLocalizedReports() {
        let snap = self.snapshot
        self.score = ChargerScorer.evaluate(
            snapshot: snap,
            stability: stability,
            stressVerdict: lastStressVerdict,
            sessionBaseline: sessionBaseline
        )
        self.batteryHealth = BatteryHealthAnalyzer.analyze(snapshot: snap)
        self.intelligence = intelligenceAnalyzer.analyze(
            snapshot: snap,
            electricityRatePerKWh: electricityRatePerKWh,
            currencySymbol: currencySymbol
        )
        self.cableAdvice = CablePortAdvisor.analyze(snapshot: snap, cableEMarkers: extended.cableEMarkers)
        self.deviceCompatibility = DeviceCompatibilityMatrix.evaluate(
            pdos: snap.activePortController?.decodedPDOs ?? [],
            negotiatedWatts: Double(snap.adapter?.watts ?? 0),
            customDevices: customDevices
        )
    }

    public func refreshNow() {
        guard !isRefreshingSnapshot else { return }
        isRefreshingSnapshot = true
        let reader = self.reader
        let targetW = self.customTargetWatts
        Task.detached(priority: .userInitiated) { [weak self] in
            let snap = reader.readSnapshot(customTargetWatts: targetW)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isRefreshingSnapshot = false
                self.ingest(snap)
            }
        }
    }

    /// Synchronous snapshot read for immediate point-in-time wizards (e.g. Cable A/B capture) and unit tests.
    public func refreshNowSync() {
        let snap = reader.readSnapshot(customTargetWatts: customTargetWatts)
        ingest(snap)
    }

    public func setChargeLimiterMode(_ newMode: ChargeLimiterMode, applyImmediately: Bool = true) {
        if newMode == .topUpTo100 {
            chargeLimiter.startTopUpTo100()
        } else {
            chargeLimiter.mode = newMode
        }
        chargeLimiter.clearAutoActionSuspension()
        guard applyImmediately, chargeLimiter.isOptInEnabled else { return }
        let eval = chargeLimiter.evaluate(snapshot: snapshot)
        guard eval.action != .none else {
            showToast(eval.reason)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let res = await self.chargeLimiter.applyActionAsync(eval.action, privileged: true)
            self.eventTracker.appendCustom(
                category: .limiter,
                title: res.ok ? "Charge Limiter Applied" : "Charge Limiter Action Failed",
                detail: res.message,
                severity: res.ok ? "info" : "warning"
            )
            self.events = self.eventTracker.events
            self.showToast(res.message)
        }
    }

    public func ingest(_ snap: ChargerSnapshot) {
        self.snapshot = snap

        if let restored = chargeLimiter.checkTopUpAutoRestore(snapshot: snap) {
            eventTracker.appendCustom(
                category: .limiter,
                title: "Top-Up Complete — Limit Restored",
                detail: "Automatically restored \(restored.displayName).",
                severity: "info"
            )
            events = eventTracker.events
            showToast(L10n.tr("Top-Up complete — restored %@", restored.displayName))
        }

        // Clear stale stress test verdict & refresh session baseline when unplugging or switching chargers
        let currentFP = ChargerProfileStore.fingerprint(for: snap)
        if !snap.isExternalConnected {
            sessionBaseline = nil
            if isSustainedWatching {
                finalizeSustainedWatch(snapshot: snap, abortedReason: "Charger disconnected during sustained watch.")
            }
        } else if currentFP != lastRecordedFingerprint || sessionBaseline == nil {
            sessionBaseline = SessionBaselineCounters.capture(from: snap)
            if lastStressVerdict != nil && !isStressTesting {
                lastStressVerdict = nil
            }
            if isSustainedWatching && currentFP != lastRecordedFingerprint {
                finalizeSustainedWatch(snapshot: snap, abortedReason: "Charger changed during sustained watch.")
            }
        }

        stabilityTracker.record(snapshot: snap)
        self.stability = stabilityTracker.stats()
        self.score = ChargerScorer.evaluate(
            snapshot: snap,
            stability: stability,
            stressVerdict: lastStressVerdict,
            sessionBaseline: sessionBaseline
        )
        updateSustainedWatchIfActive(snapshot: snap)
        self.batteryHealth = BatteryHealthAnalyzer.analyze(snapshot: snap)
        self.intelligence = intelligenceAnalyzer.analyze(
            snapshot: snap,
            electricityRatePerKWh: electricityRatePerKWh,
            currencySymbol: currencySymbol
        )
        self.cableAdvice = CablePortAdvisor.analyze(snapshot: snap, cableEMarkers: extended.cableEMarkers)
        self.deviceCompatibility = DeviceCompatibilityMatrix.evaluate(
            pdos: snap.activePortController?.decodedPDOs ?? [],
            negotiatedWatts: Double(snap.adapter?.watts ?? 0),
            customDevices: customDevices
        )

        // Live ΔW tracking for USB Accessory Power Meter once baseline is captured
        if let baseW = accessoryBaselineMeanW,
           accessoryMeterPhase == .readyForDevice || accessoryMeterPhase == .measuringDevice || accessoryMeterPhase == .completed {
            accessoryLiveDeltaW = max(0, snap.liveSystemLoadWatts - baseW)
        }

        // Charging Curve Recorder sampling
        if isRecordingCurve {
            recordChargingCurvePoint(snapshot: snap)
        }

        eventTracker.ingest(snap)
        self.events = eventTracker.events

        // Keep limiter override state synchronized with actual hardware keys
        chargeLimiter.reconcileWithHardware(snapshot: snap)

        // Automated Charge Limiter / Sailing Mode / Heat Protection evaluation & guarded execution
        if chargeLimiter.isOptInEnabled {
            let eval = chargeLimiter.evaluate(snapshot: snap)
            if eval.action != .none,
               !chargeLimiter.isHelperBusy,
               chargeLimiter.autoActionSuspendedReason == nil {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let res = await self.chargeLimiter.applyActionAsync(eval.action, privileged: true)
                    if res.ok {
                        self.eventTracker.appendCustom(
                            category: .limiter,
                            title: "Limiter: \(eval.action.rawValue)",
                            detail: eval.reason,
                            severity: "info"
                        )
                    } else {
                        self.chargeLimiter.suspendAutoActions(reason: res.message)
                        self.eventTracker.appendCustom(
                            category: .limiter,
                            title: "Limiter Auto-Action Paused",
                            detail: res.message,
                            severity: "warning"
                        )
                    }
                    self.events = self.eventTracker.events
                }
            }
        }

        refreshExtendedTelemetryIfNeeded(snap)
        batteryHistoryStore.recordDaily(snapshot: snap, avgWeightedRaMOhm: batteryHealth.averageWeightedRaMOhm)
        self.batteryHistory = batteryHistoryStore.entries
        self.estimatedCyclesTo80 = batteryHistoryStore.estimatedCyclesTo80Percent(
            currentCycleCount: snap.battery.cycleCount,
            currentHealthPercent: snap.battery.healthPercent
        )
        self.batteryForecast = batteryHistoryStore.forecastTo80Percent(
            currentCycleCount: snap.battery.cycleCount,
            currentHealthPercent: snap.battery.healthPercent
        )
        onSnapshotUpdated?(snap, intelligence)

        // History ring buffer (max 300 points = ~10 minutes at 2s; respects user pause toggle)
        let currentMaxFan = extended.fans.map(\.currentRPM).max() ?? 0
        let point = TelemetryPoint(
            timestamp: snap.timestamp,
            inputWatts: snap.liveInputWatts,
            systemWatts: snap.liveSystemLoadWatts,
            batteryWatts: snap.liveBatteryWatts,
            vbusVolts: snap.liveVbusVolts ?? 0,
            ibusAmps: snap.liveIbusAmps ?? 0,
            efficiencyPct: snap.telemetry.chargerEfficiencyPct ?? 0,
            socPercent: snap.battery.socMacOS,
            batteryTempC: batteryHealth.peakBatteryTempC ?? snap.battery.temperatureC ?? 0,
            maxFanRPM: currentMaxFan
        )
        if !isHistoryPaused {
            history.append(point)
            if history.count > 300 { history.removeFirst() }
        }
        if isRecordingSession {
            recordedPoints.append(point)
            if recordedPoints.count > 7200 { recordedPoints.removeFirst() }
        }

        // Auto-save charger profile & session benchmark tracking
        if let fp = currentFP {
            if fp != lastRecordedFingerprint {
                // Finalize any previous charger's session before starting the new one
                finalizeBenchmarkSessionIfNeeded(snapshot: snap)
                let alreadyKnown = profileStore.profiles.contains { $0.id == fp }
                profileStore.record(snapshot: snap, score: score, stressVerdict: lastStressVerdict)
                if alreadyKnown {
                    profileStore.incrementConnectionCount(for: fp)
                }
                lastRecordedFingerprint = fp
                startBenchmarkSession(snapshot: snap, fingerprint: fp)
            } else {
                profileStore.record(snapshot: snap, score: score, stressVerdict: lastStressVerdict)
                updateBenchmarkSession(snapshot: snap)
            }
            savedProfiles = profileStore.profiles
        } else {
            finalizeBenchmarkSessionIfNeeded(snapshot: snap)
            lastRecordedFingerprint = nil
        }
    }

    // MARK: - Benchmark Session Tracking

    private func startBenchmarkSession(snapshot: ChargerSnapshot, fingerprint: String) {
        activeSessionStart = snapshot.timestamp
        activeSessionStartSoc = snapshot.battery.socMacOS
        activeSessionPeakW = snapshot.liveInputWatts
        activeSessionPeakTempC = batteryHealth.peakBatteryTempC
        activeSessionWallWh = intelligence.energy.wallInputWh
        activeSessionStoredWh = intelligence.energy.batteryStoredWh
        activeSessionWasteWh = intelligence.energy.wasteHeatWh
        activeSessionCost = intelligence.energy.estimatedCost
        activeSessionChargerName = snapshot.adapter?.displayTitle ?? "Charger"
        activeSessionFingerprint = fingerprint
    }

    private func updateBenchmarkSession(snapshot: ChargerSnapshot) {
        activeSessionPeakW = max(activeSessionPeakW, snapshot.liveInputWatts)
        if let t = batteryHealth.peakBatteryTempC {
            activeSessionPeakTempC = max(activeSessionPeakTempC ?? t, t)
        }
        // Snapshot running Wh accumulators while connected (before unplug resets intelligenceAnalyzer)
        activeSessionWallWh = max(activeSessionWallWh, intelligence.energy.wallInputWh)
        activeSessionStoredWh = max(activeSessionStoredWh, intelligence.energy.batteryStoredWh)
        activeSessionWasteWh = max(activeSessionWasteWh, intelligence.energy.wasteHeatWh)
        activeSessionCost = max(activeSessionCost, intelligence.energy.estimatedCost)
    }

    private func finalizeBenchmarkSessionIfNeeded(snapshot: ChargerSnapshot) {
        guard let start = activeSessionStart else { return }
        let dur = snapshot.timestamp.timeIntervalSince(start)
        if dur >= 60 {
            let rec = ChargingSessionRecord(
                chargerFingerprint: activeSessionFingerprint,
                chargerName: activeSessionChargerName,
                startedAt: start,
                endedAt: snapshot.timestamp,
                startSoc: activeSessionStartSoc,
                endSoc: snapshot.battery.socMacOS,
                peakInputWatts: activeSessionPeakW,
                wallInputWh: activeSessionWallWh,
                batteryStoredWh: activeSessionStoredWh,
                wasteHeatWh: activeSessionWasteWh,
                peakBatteryTempC: activeSessionPeakTempC,
                estimatedCost: activeSessionCost
            )
            sessionStore.add(rec)
            savedSessions = sessionStore.sessions
        }
        activeSessionStart = nil
        activeSessionWallWh = 0
        activeSessionStoredWh = 0
        activeSessionWasteWh = 0
        activeSessionCost = 0
    }

    // MARK: - Profile & Session Store Mutators

    public func renameProfile(id: String, newName: String) {
        profileStore.rename(id: id, newName: newName)
        savedProfiles = profileStore.profiles
    }

    public func deleteProfile(id: String) {
        profileStore.delete(id: id)
        savedProfiles = profileStore.profiles
    }

    public func deleteSession(id: UUID) {
        sessionStore.delete(id: id)
        savedSessions = sessionStore.sessions
    }

    public func clearTimeline() {
        eventTracker.clear()
        events = []
    }

    public func refreshExtendedNow() {
        lastPowerLogRefresh = nil
        lastSlowRefresh = nil
        refreshExtendedTelemetryIfNeeded(snapshot)
    }

    /// Triggered on macOS system wake (`NSWorkspace.didWakeNotification`) to refresh sleep drain logs immediately.
    public func handleSystemWake() {
        lastPowerLogRefresh = nil
        lastSlowRefresh = nil
        refreshNow()
    }

    /// Exports the live oscilloscope ring buffer as CSV.
    public func exportHistoryCSV() -> String {
        Self.formatPointsCSV(history)
    }

    // MARK: - Live Session Recorder & Bench Report

    public func startRecordingSession() {
        recordedPoints = []
        recordingStartedAt = Date()
        isRecordingSession = true
        showToast(L10n.tr("Session recording started"))
    }

    public func stopRecordingSession() {
        isRecordingSession = false
        showToast(L10n.tr("Recorded %d sample(s)", recordedPoints.count))
    }

    public func clearRecordedSession() {
        isRecordingSession = false
        recordedPoints = []
        recordingStartedAt = nil
    }

    public func exportRecordedSessionCSV() -> String {
        Self.formatPointsCSV(recordedPoints.isEmpty ? history : recordedPoints)
    }

    public func exportRecordedBenchReportMarkdown() -> String {
        let pts = recordedPoints.isEmpty ? history : recordedPoints
        return Self.formatBenchReportMarkdown(points: pts, snapshot: snapshot, score: score)
    }

    public static func formatPointsCSV(_ points: [TelemetryPoint]) -> String {
        var rows = ["Timestamp,InputW,SystemW,BatteryW,VbusV,IbusA,EfficiencyPct,SoCPct,BatteryTempC,MaxFanRPM"]
        let fmt = ISO8601DateFormatter()
        for pt in points {
            rows.append(String(
                format: "%@,%.2f,%.2f,%.2f,%.3f,%.3f,%.1f,%d,%.2f,%.0f",
                fmt.string(from: pt.timestamp),
                pt.inputWatts, pt.systemWatts, pt.batteryWatts,
                pt.vbusVolts, pt.ibusAmps, pt.efficiencyPct,
                pt.socPercent, pt.batteryTempC, pt.maxFanRPM
            ))
        }
        return rows.joined(separator: "\n")
    }

    public static func formatBenchReportMarkdown(
        points: [TelemetryPoint],
        snapshot: ChargerSnapshot,
        score: ChargerScoreReport
    ) -> String {
        let fmt = ISO8601DateFormatter()
        let count = points.count
        let durSec: Double = {
            guard let first = points.first, let last = points.last else { return 0 }
            return max(0, last.timestamp.timeIntervalSince(first.timestamp))
        }()
        let avgIn = count > 0 ? points.reduce(0.0) { $0 + $1.inputWatts } / Double(count) : 0
        let maxIn = points.map(\.inputWatts).max() ?? 0
        let avgSys = count > 0 ? points.reduce(0.0) { $0 + $1.systemWatts } / Double(count) : 0
        let maxSys = points.map(\.systemWatts).max() ?? 0
        let avgBat = count > 0 ? points.reduce(0.0) { $0 + $1.batteryWatts } / Double(count) : 0
        let vbusSamples = points.map(\.vbusVolts).filter { $0 > 1.0 }
        let minV = vbusSamples.min() ?? 0
        let maxV = vbusSamples.max() ?? 0
        let maxTemp = points.map(\.batteryTempC).max() ?? 0
        let maxFan = points.map(\.maxFanRPM).max() ?? 0
        let adapterName = snapshot.adapter.map { "\($0.name ?? $0.familyName) (\($0.watts)W)" } ?? "Battery Only"

        var lines: [String] = []
        lines.append("# VoltScope Bench Session Report")
        lines.append("")
        lines.append("- **Generated:** \(fmt.string(from: Date()))")
        lines.append("- **Mac:** \(snapshot.macProfile.displayName) (`\(snapshot.macModel)`)")
        lines.append("- **Power Source:** \(adapterName) · Score **\(score.totalScore)/100 (\(score.grade))**")
        lines.append(String(format: "- **Duration:** %.0f s (%d samples)", durSec, count))
        lines.append("")
        lines.append("| Metric | Average | Peak / Range |")
        lines.append("| :--- | ---: | ---: |")
        lines.append(String(format: "| DC-In Power | %.2f W | %.2f W peak |", avgIn, maxIn))
        lines.append(String(format: "| System Load | %.2f W | %.2f W peak |", avgSys, maxSys))
        lines.append(String(format: "| Battery Flow | %+.2f W | %d%% → %d%% SoC |", avgBat, points.first?.socPercent ?? snapshot.battery.socMacOS, points.last?.socPercent ?? snapshot.battery.socMacOS))
        lines.append(String(format: "| VBUS Regulation | — | %.2f V – %.2f V |", minV, maxV))
        lines.append(String(format: "| Peak Battery Temp | — | %.1f °C |", maxTemp))
        lines.append(String(format: "| Peak Fan Speed | — | %.0f RPM |", maxFan))
        return lines.joined(separator: "\n")
    }

    /// Exports the daily battery health history log as CSV.
    public func exportBatteryHistoryCSV() -> String {
        batteryHistoryStore.exportCSV()
    }

    private func refreshExtendedTelemetryIfNeeded(_ snap: ChargerSnapshot) {
        let now = Date()
        // Refresh expensive `pmset -g log` only on startup, system wake, manual refresh, or every 15 min when UI is visible
        let powerLogInterval: TimeInterval = isForegroundUIVisible ? 900 : 3600
        if !isRefreshingPowerLog && (lastPowerLogRefresh == nil || now.timeIntervalSince(lastPowerLogRefresh!) >= powerLogInterval) {
            isRefreshingPowerLog = true
            lastPowerLogRefresh = now
            let soc = snap.battery.socMacOS
            let onAC = snap.isExternalConnected
            Task.detached(priority: .utility) { [weak self] in
                let log = PowerLogReader.readLivePowerLog(currentSoc: soc, isOnAC: onAC)
                let policy = PowerLogReader.readLivePowerPolicy()
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.cachedPowerLog = log
                    self.cachedPowerPolicy = policy
                    self.isRefreshingPowerLog = false
                    self.extended = ExtendedSystemTelemetry(
                        usageHistory: log.buckets,
                        sleepDrainEvents: log.sleepEvents,
                        cableEMarkers: self.extended.cableEMarkers,
                        connectedDevices: self.extended.connectedDevices,
                        usbHostPorts: self.extended.usbHostPorts,
                        topProcesses: self.extended.topProcesses,
                        fans: self.extended.fans,
                        smcBatteryRailWatts: self.extended.smcBatteryRailWatts,
                        subsystemPower: self.extended.subsystemPower,
                        accessoryBatteries: self.extended.accessoryBatteries,
                        powerPolicy: policy
                    )
                }
            }
        }

        // Refresh processes (via zero-fork libproc), USB/eMarker, SMC fans & accessories: 4s when visible, 30s in background
        let slowInterval: TimeInterval = isForegroundUIVisible ? 4 : 30
        if !isRefreshingSlow && (lastSlowRefresh == nil || now.timeIntervalSince(lastSlowRefresh!) >= slowInterval) {
            let isInitialSlowRefresh = (lastSlowRefresh == nil)
            isRefreshingSlow = true
            lastSlowRefresh = now
            let sysW = snap.liveSystemLoadWatts
            let assertions = snap.powerAssertions
            let smc = smcClient
            let ioReport = ioReportReader
            let shouldScanProcsAndUSB = isForegroundUIVisible || isInitialSlowRefresh
            Task.detached(priority: .utility) { [weak self] in
                let markers = CableAndUSBReader.readAllCableEMarkers()
                let devices = shouldScanProcsAndUSB ? CableAndUSBReader.readConnectedUSBAndThunderboltDevices() : []
                let hostPorts = shouldScanProcsAndUSB ? CableAndUSBReader.readUSBHostPortHealth() : []
                let procs = shouldScanProcsAndUSB ? ProcessAndSystemPowerReader.readTopProcesses(
                    systemWatts: sysW,
                    assertions: assertions,
                    limit: 8
                ) : []
                let fans = smc.readFans()
                let railW = smc.readBatteryRailWatts()
                let subPower = ioReport.sampleDelta()
                let acc = shouldScanProcsAndUSB ? ProcessAndSystemPowerReader.readAccessoryBatteries() : []
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isRefreshingSlow = false
                    self.extended = ExtendedSystemTelemetry(
                        usageHistory: self.cachedPowerLog.buckets,
                        sleepDrainEvents: self.cachedPowerLog.sleepEvents,
                        cableEMarkers: markers,
                        connectedDevices: shouldScanProcsAndUSB ? devices : self.extended.connectedDevices,
                        usbHostPorts: shouldScanProcsAndUSB ? hostPorts : self.extended.usbHostPorts,
                        topProcesses: shouldScanProcsAndUSB ? procs : self.extended.topProcesses,
                        fans: fans,
                        smcBatteryRailWatts: railW,
                        subsystemPower: subPower ?? self.extended.subsystemPower,
                        accessoryBatteries: shouldScanProcsAndUSB ? acc : self.extended.accessoryBatteries,
                        powerPolicy: self.cachedPowerPolicy
                    )
                    self.cableAdvice = CablePortAdvisor.analyze(snapshot: self.snapshot, cableEMarkers: markers)
                }
            }
        }
    }

    // MARK: - 30s Load & Voltage-Sag Stress Test

    public func startStressTest(durationSeconds: Int = 30) {
        guard !isStressTesting, snapshot.isExternalConnected else { return }
        isStressTesting = true
        stressProgress = 0
        stressPhaseLabel = "Baseline"
        stressSamples = []
        lastStressVerdict = nil

        let totalSec = max(6, durationSeconds)
        let baselineSec = min(3, max(1, totalSec / 10))
        let start = Date()
        let nominalV = snapshot.activePortController?.activeContractRdo?.operatingVoltageV ?? snapshot.liveVbusVolts

        stressTask = Task { [weak self] in
            var loadTasks: [Task<Void, Never>] = []
            defer { loadTasks.forEach { $0.cancel() } }

            var abortedReason: String? = nil

            for step in 1...totalSec {
                if Task.isCancelled {
                    abortedReason = "Cancelled"
                    break
                }

                // Ramp high-priority P-core load after unloaded baseline window
                if step == baselineSec + 1 {
                    await MainActor.run { [weak self] in
                        self?.stressPhaseLabel = "P-Core Load Ramp"
                    }
                    let workers = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 1))
                    loadTasks = (0..<workers).map { idx in
                        Task.detached(priority: .userInitiated) {
                            var a = 1.0001 + Double(idx) * 0.013
                            var b = 0.9997
                            while !Task.isCancelled {
                                for _ in 0..<40_000 {
                                    a = fma(a, b, 0.000123)
                                    b = sin(a) * cos(b) + 1.00001
                                    if !a.isFinite || abs(a) > 1e6 { a = 1.0001 }
                                }
                                await Task.yield()
                            }
                            _ = a + b
                        }
                    }
                }

                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled {
                    abortedReason = "Cancelled"
                    break
                }
                guard let self else { return }
                let snap = await Task.detached(priority: .userInitiated) { [reader = self.reader, target = self.customTargetWatts] in
                    reader.readSnapshot(customTargetWatts: target)
                }.value
                self.ingest(snap)

                if !snap.isExternalConnected {
                    abortedReason = "Charger disconnected mid-test."
                    break
                }
                let peakBatTemp = snap.smcSensors.batteryTempsC.max() ?? snap.battery.temperatureC ?? 0
                if snap.thermalPressure == .critical || peakBatTemp >= 43.0 {
                    abortedReason = String(format: "Thermal safety cutoff triggered (%.1f°C / %@).", peakBatTemp, snap.thermalPressure.rawValue)
                    break
                }

                let elapsed = Date().timeIntervalSince(start)
                let sample = StressTestSample(
                    elapsedSec: elapsed,
                    vbusV: snap.liveVbusVolts ?? 0,
                    ibusA: snap.liveIbusAmps ?? 0,
                    watts: snap.liveInputWatts
                )
                self.stressSamples.append(sample)
                self.stressProgress = Double(step) / Double(totalSec)
            }

            loadTasks.forEach { $0.cancel() }

            guard let self else { return }
            self.isStressTesting = false
            self.stressPhaseLabel = ""

            if let reason = abortedReason {
                self.stressProgress = 0
                if reason != "Cancelled" {
                    self.eventTracker.appendCustom(
                        category: .negotiation,
                        title: "Stress Test Aborted",
                        detail: reason,
                        severity: "warning"
                    )
                    self.events = self.eventTracker.events
                    self.showToast(L10n.tr("Stress test aborted: %@", reason))
                }
                return
            }

            let verdict = LoadStressAnalyzer.evaluate(samples: self.stressSamples, nominalVoltageV: nominalV)
            self.lastStressVerdict = verdict
            self.stressProgress = 1.0
            self.eventTracker.appendCustom(
                category: .negotiation,
                title: verdict.passed ? "Load Stress Test Passed" : "Load Stress Test Warning",
                detail: verdict.summary,
                severity: verdict.passed ? "info" : "warning"
            )
            self.events = self.eventTracker.events
            self.showToast(verdict.passed ? L10n.tr("Stress test passed!") : L10n.tr("Stress test warning — check Telemetry"))
            self.refreshNow()
        }
    }

    public func cancelStressTest() {
        stressTask?.cancel()
        stressTask = nil
        isStressTesting = false
        stressPhaseLabel = ""
        stressProgress = 0
    }

    // MARK: - Passive Sustained-Load Watch (5 / 15 min)

    public func startSustainedWatch(durationMinutes: Int = 5) {
        guard !isSustainedWatching, snapshot.isExternalConnected else { return }
        let mins = max(1, min(60, durationMinutes))
        isSustainedWatching = true
        sustainedWatchTargetMinutes = mins
        sustainedWatchDurationSec = Double(mins * 60)
        sustainedWatchProgress = 0
        sustainedWatchElapsedSec = 0
        lastSustainedVerdict = nil

        let startW = snapshot.adapter?.watts ?? Int(snapshot.liveInputWatts.rounded())
        sustainedWatchStart = snapshot.timestamp
        sustainedStartNegotiatedW = startW
        sustainedMinNegotiatedW = startW
        sustainedLastNegotiatedW = startW
        sustainedPeakLiveW = snapshot.liveInputWatts
        sustainedMinVbus = snapshot.liveVbusVolts
        sustainedMaxVbus = snapshot.liveVbusVolts
        sustainedDropEvents = 0
        sustainedStartResets = snapshot.chargerHealth.resetCounter
        sustainedStartFaults = snapshot.activePortController?.totalFaultCount ?? 0

        eventTracker.appendCustom(
            category: .negotiation,
            title: "Sustained Watch Started (\(mins) min)",
            detail: "Passively monitoring \(snapshot.adapter?.displayTitle ?? "charger") for wattage drops, VBUS drift, or resets.",
            severity: "info"
        )
        events = eventTracker.events
        showToast(L10n.tr("Started %d-min Sustained Watch", mins))
    }

    public func cancelSustainedWatch() {
        guard isSustainedWatching else { return }
        isSustainedWatching = false
        sustainedWatchStart = nil
        sustainedWatchProgress = 0
        sustainedWatchElapsedSec = 0
        showToast(L10n.tr("Sustained watch cancelled"))
    }

    private func updateSustainedWatchIfActive(snapshot snap: ChargerSnapshot) {
        guard isSustainedWatching, let start = sustainedWatchStart, snap.isExternalConnected else { return }
        let elapsed = max(0, snap.timestamp.timeIntervalSince(start))
        sustainedWatchElapsedSec = elapsed
        sustainedWatchProgress = min(1.0, elapsed / max(1.0, sustainedWatchDurationSec))

        let curW = snap.adapter?.watts ?? 0
        if curW > 0 {
            if sustainedMinNegotiatedW == 0 { sustainedMinNegotiatedW = curW }
            sustainedMinNegotiatedW = min(sustainedMinNegotiatedW, curW)
            if sustainedLastNegotiatedW > 0 && curW <= sustainedLastNegotiatedW - 5 {
                sustainedDropEvents += 1
            }
            sustainedLastNegotiatedW = curW
        }
        sustainedPeakLiveW = max(sustainedPeakLiveW, snap.liveInputWatts)
        if let v = snap.liveVbusVolts, v > 3.0 {
            sustainedMinVbus = min(sustainedMinVbus ?? v, v)
            sustainedMaxVbus = max(sustainedMaxVbus ?? v, v)
        }

        if elapsed >= sustainedWatchDurationSec {
            finalizeSustainedWatch(snapshot: snap, abortedReason: nil)
        }
    }

    private func finalizeSustainedWatch(snapshot snap: ChargerSnapshot, abortedReason: String?) {
        guard let start = sustainedWatchStart else {
            isSustainedWatching = false
            return
        }
        isSustainedWatching = false
        sustainedWatchStart = nil

        let resets = max(0, snap.chargerHealth.resetCounter - sustainedStartResets)
        let newFaults = max(0, (snap.activePortController?.totalFaultCount ?? sustainedStartFaults) - sustainedStartFaults)
        let minV = sustainedMinVbus ?? 0
        let maxV = sustainedMaxVbus ?? 0

        let passed: Bool
        let summary: String
        if let reason = abortedReason {
            passed = false
            summary = reason
            sustainedWatchProgress = 0
        } else {
            passed = sustainedDropEvents == 0 && resets == 0 && newFaults == 0
            sustainedWatchProgress = 1.0
            if passed {
                summary = String(
                    format: "Held %d W steadily for %.0f min (peak %.1f W, VBUS %.2f–%.2f V, 0 drops/resets).",
                    sustainedStartNegotiatedW,
                    max(1, snap.timestamp.timeIntervalSince(start) / 60.0),
                    sustainedPeakLiveW, minV, maxV
                )
            } else {
                summary = String(
                    format: "Instability observed over %.0f min: %d wattage drop(s) (min %d W), %d reset(s), %d new fault(s).",
                    max(1, snap.timestamp.timeIntervalSince(start) / 60.0),
                    sustainedDropEvents, sustainedMinNegotiatedW, resets, newFaults
                )
            }
        }

        let verdict = SustainedWatchVerdict(
            startedAt: start,
            completedAt: snap.timestamp,
            startNegotiatedWatts: sustainedStartNegotiatedW,
            minNegotiatedWatts: sustainedMinNegotiatedW,
            peakLiveWatts: sustainedPeakLiveW,
            minVbusV: minV,
            maxVbusV: maxV,
            wattageDropEvents: sustainedDropEvents,
            resetsObserved: resets,
            newFaultsObserved: newFaults,
            passed: passed,
            summary: summary
        )
        lastSustainedVerdict = verdict
        eventTracker.appendCustom(
            category: .negotiation,
            title: passed ? "Sustained Watch Passed" : "Sustained Watch Warning",
            detail: summary,
            severity: passed ? "info" : "warning"
        )
        events = eventTracker.events
        showToast(passed ? "Sustained watch passed!" : "Sustained watch: \(summary)")
    }

    // MARK: - Cable A/B & Flip Capture

    public func captureCableSample(label: String) -> CableCaptureSample {
        refreshNowSync()
        return CableCaptureSample(
            label: label,
            capturedAt: Date(),
            negotiatedWatts: Double(snapshot.adapter?.watts ?? 0),
            vbusV: snapshot.liveVbusVolts ?? 0,
            ibusA: snapshot.liveIbusAmps ?? 0,
            orientation: snapshot.activePowerPort?.plugOrientation ?? "Unknown",
            maxPdoCurrentA: snapshot.activePortController?.decodedPDOs.map(\.maxCurrentA).max() ?? 0,
            faultCount: snapshot.activePortController?.totalFaultCount ?? 0
        )
    }

    // MARK: - Custom Devices (Compatibility Matrix)

    public func addCustomDevice(_ device: CustomDeviceSpec) {
        let trimmed = device.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var copy = device
        copy.name = trimmed
        customDevices.append(copy)
        CustomDeviceStore.save(customDevices)
        deviceCompatibility = DeviceCompatibilityMatrix.evaluate(
            pdos: snapshot.activePortController?.decodedPDOs ?? [],
            negotiatedWatts: Double(snapshot.adapter?.watts ?? 0),
            customDevices: customDevices
        )
        showToast(L10n.tr("Added %@ to My Devices", trimmed))
    }

    public func deleteCustomDevice(id: UUID) {
        customDevices.removeAll { $0.id == id }
        CustomDeviceStore.save(customDevices)
        deviceCompatibility = DeviceCompatibilityMatrix.evaluate(
            pdos: snapshot.activePortController?.decodedPDOs ?? [],
            negotiatedWatts: Double(snapshot.adapter?.watts ?? 0),
            customDevices: customDevices
        )
        showToast(L10n.tr("Removed custom device"))
    }

    // MARK: - Tool 1: USB Accessory Power Meter (ΔW via AppleSMC PSTR)

    public func startAccessoryBaseline() {
        accessoryMeterTask?.cancel()
        accessoryMeterPhase = .capturingBaseline
        accessoryMeterProgress = 0
        accessoryBaselineSamplesW = []
        accessoryBaselineMeanW = nil
        accessoryBaselineNoiseW = nil
        accessoryLiveDeltaW = nil
        lastAccessoryReading = nil

        let totalSteps = 10 // 5s @ 0.5s
        accessoryMeterTask = Task { [weak self] in
            var samples: [Double] = []
            for step in 1...totalSteps {
                if Task.isCancelled { return }
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return }
                guard let self else { return }
                let snap = await Task.detached(priority: .userInitiated) { [reader = self.reader, target = self.customTargetWatts] in
                    reader.readSnapshot(customTargetWatts: target)
                }.value
                self.ingest(snap)
                samples.append(snap.liveSystemLoadWatts)
                self.accessoryMeterProgress = Double(step) / Double(totalSteps)
            }
            guard let self else { return }
            let stats = AccessoryPowerMeterAnalyzer.meanAndStdDev(samples)
            self.accessoryBaselineSamplesW = samples
            self.accessoryBaselineMeanW = stats.mean
            self.accessoryBaselineNoiseW = stats.stdDev
            self.accessoryLiveDeltaW = 0
            self.accessoryMeterPhase = .readyForDevice
            self.accessoryMeterProgress = 1.0
            self.showToast(String(format: "Baseline %.1f W captured — plug in your USB device", stats.mean))
        }
    }

    public func startAccessoryMeasurement() {
        guard !accessoryBaselineSamplesW.isEmpty else { return }
        accessoryMeterTask?.cancel()
        accessoryMeterPhase = .measuringDevice
        accessoryMeterProgress = 0

        let totalSteps = 12 // 6s @ 0.5s
        let baselineCopy = accessoryBaselineSamplesW
        accessoryMeterTask = Task { [weak self] in
            var loaded: [Double] = []
            for step in 1...totalSteps {
                if Task.isCancelled { return }
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return }
                guard let self else { return }
                let snap = await Task.detached(priority: .userInitiated) { [reader = self.reader, target = self.customTargetWatts] in
                    reader.readSnapshot(customTargetWatts: target)
                }.value
                self.ingest(snap)
                loaded.append(snap.liveSystemLoadWatts)
                if let baseMean = self.accessoryBaselineMeanW {
                    self.accessoryLiveDeltaW = max(0, snap.liveSystemLoadWatts - baseMean)
                }
                self.accessoryMeterProgress = Double(step) / Double(totalSteps)
            }
            guard let self else { return }
            let reading = AccessoryPowerMeterAnalyzer.evaluate(
                baselineSamplesW: baselineCopy,
                loadedSamplesW: loaded,
                fullPackWh: self.snapshot.battery.fullPackWh,
                electricityRatePerKWh: self.electricityRatePerKWh
            )
            self.lastAccessoryReading = reading
            self.accessoryLiveDeltaW = reading.deltaWatts
            self.accessoryMeterPhase = .completed
            self.accessoryMeterProgress = 1.0
            self.showToast(String(format: "Measured %.2f W (~%.0f mA @ 5V)", reading.deltaWatts, reading.estimatedCurrentMaAt5V))
        }
    }

    public func resetAccessoryMeter() {
        accessoryMeterTask?.cancel()
        accessoryMeterTask = nil
        accessoryMeterPhase = .idle
        accessoryMeterProgress = 0
        accessoryBaselineSamplesW = []
        accessoryBaselineMeanW = nil
        accessoryBaselineNoiseW = nil
        accessoryLiveDeltaW = nil
        lastAccessoryReading = nil
    }

    // MARK: - Tool 3: Multi-Port Charger Splitter Test

    public func captureSplitterBaseline() {
        refreshNowSync()
        guard snapshot.isExternalConnected else { return }
        splitterTask?.cancel()
        let w = Double(snapshot.adapter?.watts ?? 0)
        splitterBaselineWatts = w > 0 ? w : snapshot.liveInputWatts
        splitterPhase = .baselineCaptured
        splitterProgress = 0
        lastSplitterVerdict = nil
        showToast(String(format: "Port 1 baseline: %.0f W — plug 2nd device into charger & Start Watch", splitterBaselineWatts ?? 0))
    }

    public func startSplitterWatch(durationSeconds: Int = 15) {
        guard let baseW = splitterBaselineWatts, baseW > 0 else { return }
        splitterTask?.cancel()
        splitterPhase = .watching
        splitterProgress = 0
        lastSplitterVerdict = nil

        let totalSteps = max(6, durationSeconds * 2) // 0.5s intervals
        splitterTask = Task { [weak self] in
            var captured: [SplitterSample] = []
            for step in 1...totalSteps {
                if Task.isCancelled { return }
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return }
                guard let self else { return }
                let snap = await Task.detached(priority: .userInitiated) { [reader = self.reader, target = self.customTargetWatts] in
                    reader.readSnapshot(customTargetWatts: target)
                }.value
                self.ingest(snap)
                captured.append(SplitterSample(
                    timestamp: snap.timestamp,
                    isExternalConnected: snap.isExternalConnected,
                    negotiatedWatts: Double(snap.adapter?.watts ?? 0),
                    liveInputWatts: snap.liveInputWatts,
                    vbusV: snap.liveVbusVolts ?? 0
                ))
                self.splitterProgress = Double(step) / Double(totalSteps)
            }
            guard let self else { return }
            let verdict = MultiPortSplitterAnalyzer.evaluate(baselineWatts: baseW, samples: captured)
            self.lastSplitterVerdict = verdict
            self.splitterPhase = .completed
            self.splitterProgress = 1.0
            self.eventTracker.appendCustom(
                category: .negotiation,
                title: verdict.passed ? "Multi-Port Splitter: Seamless" : "Multi-Port Splitter: Renegotiated",
                detail: verdict.summary,
                severity: verdict.passed ? "info" : "warning"
            )
            self.events = self.eventTracker.events
            self.showToast(verdict.summary)
        }
    }

    public func resetSplitterTest() {
        splitterTask?.cancel()
        splitterTask = nil
        splitterPhase = .idle
        splitterBaselineWatts = nil
        splitterProgress = 0
        lastSplitterVerdict = nil
    }

    // MARK: - Tool 4: Port-by-Port MacBook Health Sweep

    public func captureCurrentPortForSweep() {
        refreshNowSync()
        guard snapshot.isExternalConnected, let port = snapshot.activePowerPort else { return }
        let pc = snapshot.activePortController
        let cleanName = port.name.replacingOccurrences(of: "Port-", with: "")
        let matchingHost = extended.usbHostPorts.first { $0.portLabel == cleanName }

        let entry = PortSweepEntry(
            portID: port.id,
            portName: cleanName,
            capturedAt: snapshot.timestamp,
            negotiatedWatts: Double(snapshot.adapter?.watts ?? 0),
            vbusV: snapshot.liveVbusVolts ?? 0,
            ibusA: snapshot.liveIbusAmps ?? 0,
            orientation: port.plugOrientation ?? "—",
            faultCount: pc?.totalFaultCount ?? 0,
            usb3LinkFailures: matchingHost?.usb3LinkFailureCount ?? 0,
            overcurrentCount: max(port.overcurrentCount ?? 0, matchingHost?.overcurrentCount ?? 0)
        )
        if let idx = portSweepEntries.firstIndex(where: { $0.portID == entry.portID }) {
            portSweepEntries[idx] = entry
        } else {
            portSweepEntries.append(entry)
        }
        portSweepReport = PortSweepAnalyzer.evaluate(entries: portSweepEntries)
        showToast("Captured \(cleanName) (\(Int(entry.negotiatedWatts)) W)")
    }

    public func clearPortSweep() {
        portSweepEntries.removeAll()
        portSweepReport = nil
    }

    // MARK: - Tool 5: Charging Curve Recorder

    public func toggleCurveRecording() {
        isRecordingCurve.toggle()
        if isRecordingCurve {
            recordChargingCurvePoint(snapshot: snapshot, force: true)
            showToast(L10n.tr("Charging curve recording started"))
        } else {
            showToast(L10n.tr("Charging curve recording paused (%d pts)", chargingCurvePoints.count))
        }
    }

    public func clearCurveRecording() {
        isRecordingCurve = false
        chargingCurvePoints.removeAll()
        chargingCurveSummary = nil
    }

    public func exportCurveCSV() -> String {
        ChargingCurveAnalyzer.exportCSV(points: chargingCurvePoints)
    }

    private func recordChargingCurvePoint(snapshot snap: ChargerSnapshot, force: Bool = false) {
        let shouldAppend: Bool
        if force || chargingCurvePoints.isEmpty {
            shouldAppend = true
        } else if let last = chargingCurvePoints.last {
            shouldAppend = (last.socPercent != snap.battery.socMacOS)
                || (snap.timestamp.timeIntervalSince(last.timestamp) >= 20.0)
        } else {
            shouldAppend = true
        }
        guard shouldAppend else { return }
        let pt = ChargingCurvePoint(
            timestamp: snap.timestamp,
            socPercent: snap.battery.socMacOS,
            inputWatts: snap.liveInputWatts,
            batteryWatts: snap.liveBatteryWatts,
            batteryTempC: batteryHealth.peakBatteryTempC ?? snap.battery.temperatureC ?? 0,
            phase: intelligence.phase
        )
        chargingCurvePoints.append(pt)
        if chargingCurvePoints.count > 600 { chargingCurvePoints.removeFirst() }
        chargingCurveSummary = ChargingCurveAnalyzer.summarize(points: chargingCurvePoints)
    }

    // MARK: - Timers & IOPS Notifications

    private func restartTimer() {
        timer?.invalidate()
        guard isStarted else { return }
        let baseInterval = max(0.5, pollingIntervalSeconds)
        let interval = isForegroundUIVisible ? baseInterval : max(baseInterval, 4.0)
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshNow()
            }
        }
    }

    private func setupIOPSNotification() {
        guard runLoopSource == nil else { return }
        let box = IOPSCallbackBox(self)
        self.iopsCallbackBox = box
        let context = Unmanaged.passUnretained(box).toOpaque()
        let callback: IOPowerSourceCallbackType = { ctx in
            guard let ctx else { return }
            let box = Unmanaged<IOPSCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in
                box.monitor?.refreshNow()
            }
        }
        if let src = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
            runLoopSource = src
        }
    }
}
