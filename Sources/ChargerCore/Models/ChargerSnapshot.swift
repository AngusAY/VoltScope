import Foundation

// MARK: - Root Snapshot

public struct ChargerSnapshot: Sendable, Codable {
    public let timestamp: Date
    public let macModel: String
    public let macProfile: MacPowerProfile
    public let isExternalConnected: Bool
    public let isCharging: Bool
    public let adapter: AdapterSnapshot?
    public let allAdapters: [AdapterSnapshot]
    public let bestAdapterIndex: Int?
    public let ports: [PortHardwareSnapshot]
    public let portControllers: [PortControllerSnapshot]
    public let fedDetails: [FedDetailSnapshot]
    public let telemetry: LivePowerTelemetry
    public let smcSensors: SMCSensorSnapshot
    public let chargerHealth: ChargerHardwareHealth
    public let battery: BatteryDeepSnapshot
    public let powerAssertions: [PowerAssertionInfo]
    public let thermalPressure: ThermalPressureLevel
    public let rawEntries: [RawRegistryEntry]

    public init(
        timestamp: Date = Date(),
        macModel: String,
        macProfile: MacPowerProfile,
        isExternalConnected: Bool,
        isCharging: Bool,
        adapter: AdapterSnapshot?,
        allAdapters: [AdapterSnapshot] = [],
        bestAdapterIndex: Int? = nil,
        ports: [PortHardwareSnapshot] = [],
        portControllers: [PortControllerSnapshot] = [],
        fedDetails: [FedDetailSnapshot] = [],
        telemetry: LivePowerTelemetry = .empty,
        smcSensors: SMCSensorSnapshot = .unavailable,
        chargerHealth: ChargerHardwareHealth = .empty,
        battery: BatteryDeepSnapshot = .empty,
        powerAssertions: [PowerAssertionInfo] = [],
        thermalPressure: ThermalPressureLevel = .nominal,
        rawEntries: [RawRegistryEntry] = []
    ) {
        self.timestamp = timestamp
        self.macModel = macModel
        self.macProfile = macProfile
        self.isExternalConnected = isExternalConnected
        self.isCharging = isCharging
        self.adapter = adapter
        self.allAdapters = allAdapters
        self.bestAdapterIndex = bestAdapterIndex
        self.ports = ports
        self.portControllers = portControllers
        self.fedDetails = fedDetails
        self.telemetry = telemetry
        self.smcSensors = smcSensors
        self.chargerHealth = chargerHealth
        self.battery = battery
        self.powerAssertions = powerAssertions
        self.thermalPressure = thermalPressure
        self.rawEntries = rawEntries
    }

    /// Maps a physical power port (USB-C@1..N or MagSafe 3@1) to its exact PortControllerInfo index.
    /// Uses live hardware FET/PD state first (since macOS PortControllerInfo order can differ from USB-C@1..N).
    public func portControllerIndex(for port: PortHardwareSnapshot) -> Int? {
        guard !portControllers.isEmpty else { return nil }

        func naiveIndex(for p: PortHardwareSnapshot) -> Int? {
            if p.portType == "MagSafe 3" || p.portType == "MagSafe" {
                return portControllers.count - 1
            }
            if p.portType == "USB-C",
               let atIdx = p.name.lastIndex(of: "@"),
               let num = Int(p.name[p.name.index(after: atIdx)...]),
               num >= 1, (num - 1) < portControllers.count {
                return num - 1
            }
            return nil
        }

        // If hardware reports a live supplying PortController (FET/PD active), bind it strictly to activePowerPort
        // and keep the mapping 1-to-1 with the remaining ports.
        if isExternalConnected,
           let activePort = activePowerPort,
           let hwLive = portControllers.first(where: { $0.isHardwarePowerActive }) {
            if port.id == activePort.id {
                return hwLive.portIndex
            }
            let myNaive = naiveIndex(for: port)
            let activeNaive = naiveIndex(for: activePort)
            if myNaive == hwLive.portIndex, let swapIdx = activeNaive, swapIdx != hwLive.portIndex {
                return swapIdx
            }
            return myNaive
        }

        return naiveIndex(for: port)
    }

    /// Returns the PortControllerSnapshot bound to a specific physical port.
    public func portController(for port: PortHardwareSnapshot) -> PortControllerSnapshot? {
        guard let idx = portControllerIndex(for: port), idx < portControllers.count else { return nil }
        return portControllers[idx]
    }

    /// True if a specific PortControllerInfo index is currently supplying live power (not just a stale cached contract).
    public func isPortControllerLive(_ portIndex: Int) -> Bool {
        guard isExternalConnected else { return false }
        if let hwLive = portControllers.first(where: { $0.isHardwarePowerActive }) {
            return hwLive.portIndex == portIndex
        }
        if let activePort = activePowerPort, let mapped = portControllerIndex(for: activePort) {
            return mapped == portIndex
        }
        return activePortController?.portIndex == portIndex
    }

    /// Active physical power port currently connected (nil when on battery — never falls back to an idle MagSafe port).
    public var activePowerPort: PortHardwareSnapshot? {
        guard isExternalConnected else { return nil }
        let powerPorts = ports.filter { $0.portType == "USB-C" || $0.portType == "MagSafe 3" || $0.portType == "MagSafe" }
        // 1. Authoritative IORegistry per-port Power In source match (distinguishes charger from USB-C SSD/display)
        if let powered = powerPorts.first(where: { $0.hasActivePowerIn }) {
            return powered
        }
        // 2. MagSafe 3 family code match
        if adapter?.familyCode == 0xE000400C,
           let magsafe = powerPorts.first(where: { $0.portType == "MagSafe 3" || $0.portType == "MagSafe" }) {
            return magsafe
        }
        // 3. Active physical port match
        if let active = powerPorts.first(where: { $0.active }) {
            return active
        }
        return powerPorts.first(where: { $0.portType == "USB-C" })
    }

    /// Live active port controller matched strictly to the currently supplying physical port (nil when unplugged).
    public var activePortController: PortControllerSnapshot? {
        guard isExternalConnected else { return nil }
        // 1. Hardware FET / PD state ground truth
        if let hwLive = portControllers.first(where: { $0.isHardwarePowerActive }) {
            return hwLive
        }
        // 2. BestAdapterIndex when valid and carrying PDO/RDO data
        if let bestIdx = bestAdapterIndex,
           bestIdx >= 0, bestIdx < portControllers.count,
           portControllers[bestIdx].activeContractRdoRaw != 0 || !portControllers[bestIdx].decodedPDOs.isEmpty {
            return portControllers[bestIdx]
        }
        // 3. Bound active physical port
        if let activePort = activePowerPort, let pc = portController(for: activePort) {
            return pc
        }
        if adapter?.familyCode == 0xE000400C, let last = portControllers.last {
            return last
        }
        if let targetW = adapter?.watts, targetW > 0 {
            if let matched = portControllers.first(where: { pc in
                pc.activeContractRdoRaw != 0 && abs((pc.activeContractRdo?.operatingPowerW ?? 0) - Double(targetW)) <= 8.0
            }) {
                return matched
            }
        }
        if let withRdo = portControllers.first(where: { $0.activeContractRdoRaw != 0 }) {
            return withRdo
        }
        return portControllers.first(where: { !$0.decodedPDOs.isEmpty })
    }

    /// True briefly right after plugging in when AppleSMC already sees DC-In power
    /// but the battery gas gauge has not transitioned to charging yet.
    public var isPowerTelemetrySettling: Bool {
        guard isExternalConnected,
              (smcSensors.dcInWatts ?? 0) > 1.0,
              (telemetry.systemPowerInMw ?? 0) == 0,
              (telemetry.chargerPowerMw ?? 0) == 0 else {
            return false
        }
        if isCharging { return false }
        if let bp = battery.batteryPowerMw, bp > 500 { return false }
        if let ia = battery.instantAmperageMa, ia > 50 { return false }
        if (smcSensors.chieRaw ?? 0) != 0 || chargerHealth.chargerInhibitReason != 0 { return false }
        if battery.socMacOS >= 99 && (telemetry.batteryPowerMw ?? 0) >= -500 { return false }
        return true
    }

    /// Effective live DC-In watts (prioritizing real-time AppleSMC PDTR over 60s-buffered PowerTelemetryData).
    public var liveInputWatts: Double {
        guard isExternalConnected else { return 0 }
        if let p = smcSensors.dcInWatts, p > 0.2 { return p }
        if let p = telemetry.chargerPowerMw, p > 0 { return Double(p) / 1000.0 }
        if let p = telemetry.systemPowerInMw, p > 0 { return Double(p) / 1000.0 }
        if let v = liveVbusVolts, let i = liveIbusAmps, v > 0, i > 0 {
            return v * i
        }
        return 0
    }

    /// Effective live VBUS voltage in Volts (prioritizing real-time AppleSMC VD0R).
    public var liveVbusVolts: Double? {
        guard isExternalConnected else { return nil }
        if let v = smcSensors.dcInVolts, v > 0.5 { return v }
        if let mv = telemetry.chargerVbusMv, mv > 0 { return Double(mv) / 1000.0 }
        if let mv = telemetry.systemVoltageInMv, mv > 0 { return Double(mv) / 1000.0 }
        if let mv = adapter?.voltageMv, mv > 0 { return Double(mv) / 1000.0 }
        return nil
    }

    /// Effective live IBUS current in Amps (prioritizing real-time AppleSMC ID0R).
    public var liveIbusAmps: Double? {
        guard isExternalConnected else { return nil }
        if let a = smcSensors.dcInAmps, a > 0.01 { return a }
        if let ma = telemetry.chargerIbusMa, ma > 0 { return Double(ma) / 1000.0 }
        if let ma = telemetry.systemCurrentInMa, ma > 0 { return Double(ma) / 1000.0 }
        return nil
    }

    /// Live system load in Watts (prioritizing real-time AppleSMC PSTR).
    public var liveSystemLoadWatts: Double {
        if let w = smcSensors.systemTotalWatts, w > 0.5 { return w }
        if let mw = telemetry.systemLoadMw, mw > 0 { return Double(mw) / 1000.0 }
        if isExternalConnected {
            return max(0, liveInputWatts - liveBatteryWatts)
        }
        return abs(liveBatteryWatts)
    }

    /// Live battery power in Watts (positive = charging, negative = discharging).
    /// Prioritizes real-time hardware gas gauge (Voltage × InstantAmperage / BatteryData.BatteryPower).
    /// When unplugged and the gas gauge is still stale (0 or positive) while AppleSMC PSTR reports
    /// live system load, infers negative battery drain from PSTR until the gas gauge refreshes.
    public var liveBatteryWatts: Double {
        if isPowerTelemetrySettling {
            return liveInputWatts - liveSystemLoadWatts
        }
        let raw = rawGasGaugeBatteryWatts
        if !isExternalConnected && raw >= -0.1 {
            if let pstr = smcSensors.systemTotalWatts, pstr > 0.5 {
                return -pstr
            }
        }
        return raw
    }

    private var rawGasGaugeBatteryWatts: Double {
        if let mv = battery.voltageMv, let ma = battery.instantAmperageMa, mv > 0 {
            return (Double(mv) / 1000.0) * (Double(ma) / 1000.0)
        }
        if let mw = battery.batteryPowerMw {
            return Double(mw) / 1000.0
        }
        if let mw = telemetry.batteryPowerMw {
            return Double(mw) / 1000.0
        }
        if let mv = battery.voltageMv, let ma = battery.amperageMa, mv > 0 {
            return (Double(mv) / 1000.0) * (Double(ma) / 1000.0)
        }
        return 0
    }
}

// MARK: - Adapter

public struct AdapterSnapshot: Sendable, Codable, Identifiable, Hashable {
    public var id: String { "\(adapterID ?? 0)-\(familyCode)-\(watts)-\(serialString ?? name ?? "unknown")" }
    public let watts: Int
    public let currentMa: Int
    public let voltageMv: Int
    public let adapterID: Int?
    public let familyCode: UInt32
    public let familyName: String
    public let name: String?
    public let manufacturer: String?
    public let serialString: String?
    public let model: String?
    public let description: String?
    public let fwVersion: String?
    public let hwVersion: String?
    public let adapterPowerTier: Int?
    public let pmuConfigurationMa: Int?
    public let isWireless: Bool
    public let sharedSource: Bool
    public let usbHvcMenu: [UsbHvcEntry]
    public let usbHvcIndex: Int?

    public init(
        watts: Int,
        currentMa: Int,
        voltageMv: Int,
        adapterID: Int? = nil,
        familyCode: UInt32 = 0,
        familyName: String = "Unknown",
        name: String? = nil,
        manufacturer: String? = nil,
        serialString: String? = nil,
        model: String? = nil,
        description: String? = nil,
        fwVersion: String? = nil,
        hwVersion: String? = nil,
        adapterPowerTier: Int? = nil,
        pmuConfigurationMa: Int? = nil,
        isWireless: Bool = false,
        sharedSource: Bool = false,
        usbHvcMenu: [UsbHvcEntry] = [],
        usbHvcIndex: Int? = nil
    ) {
        self.watts = watts
        self.currentMa = currentMa
        self.voltageMv = voltageMv
        self.adapterID = adapterID
        self.familyCode = familyCode
        self.familyName = familyName
        self.name = name
        self.manufacturer = manufacturer
        self.serialString = serialString
        self.model = model
        self.description = description
        self.fwVersion = fwVersion
        self.hwVersion = hwVersion
        self.adapterPowerTier = adapterPowerTier
        self.pmuConfigurationMa = pmuConfigurationMa
        self.isWireless = isWireless
        self.sharedSource = sharedSource
        self.usbHvcMenu = usbHvcMenu
        self.usbHvcIndex = usbHvcIndex
    }

    public var displayTitle: String {
        if let name, !name.isEmpty { return name }
        if let desc = description, !desc.isEmpty { return desc }
        if watts > 0 { return "\(watts)W \(familyName)" }
        return familyName
    }
}

public struct UsbHvcEntry: Sendable, Codable, Hashable, Identifiable {
    public let index: Int
    public let maxVoltageMv: Int
    public let maxCurrentMa: Int
    public var id: Int { index }
    public var maxWatts: Double { (Double(maxVoltageMv) / 1000.0) * (Double(maxCurrentMa) / 1000.0) }

    public init(index: Int, maxVoltageMv: Int, maxCurrentMa: Int) {
        self.index = index
        self.maxVoltageMv = maxVoltageMv
        self.maxCurrentMa = maxCurrentMa
    }
}

// MARK: - Port Hardware & Cables

public struct PortHardwareSnapshot: Sendable, Codable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let portType: String
    public let active: Bool
    public let hasActivePowerIn: Bool
    public let powerSources: [PowerSourceSnapshot]
    public let activeCable: Bool?
    public let opticalCable: Bool?
    public let plugOrientation: String?
    public let pinConfiguration: PinConfigurationSnapshot?
    public let displayPortPinAssignment: String?
    public let transportsActive: [String]
    public let transportsSupported: [String]
    public let usbSuperSpeedActive: Bool?
    public let portAuthenticated: Bool?
    public let authenticationStatus: String?
    public let overcurrentCount: Int?
    public let plugEventCount: Int?
    public let fwVersion: String?

    public init(
        id: String,
        name: String,
        portType: String,
        active: Bool,
        hasActivePowerIn: Bool = false,
        powerSources: [PowerSourceSnapshot] = [],
        activeCable: Bool? = nil,
        opticalCable: Bool? = nil,
        plugOrientation: String? = nil,
        pinConfiguration: PinConfigurationSnapshot? = nil,
        displayPortPinAssignment: String? = nil,
        transportsActive: [String] = [],
        transportsSupported: [String] = [],
        usbSuperSpeedActive: Bool? = nil,
        portAuthenticated: Bool? = nil,
        authenticationStatus: String? = nil,
        overcurrentCount: Int? = nil,
        plugEventCount: Int? = nil,
        fwVersion: String? = nil
    ) {
        self.id = id
        self.name = name
        self.portType = portType
        self.active = active
        self.hasActivePowerIn = hasActivePowerIn
        self.powerSources = powerSources
        self.activeCable = activeCable
        self.opticalCable = opticalCable
        self.plugOrientation = plugOrientation
        self.pinConfiguration = pinConfiguration
        self.displayPortPinAssignment = displayPortPinAssignment
        self.transportsActive = transportsActive
        self.transportsSupported = transportsSupported
        self.usbSuperSpeedActive = usbSuperSpeedActive
        self.portAuthenticated = portAuthenticated
        self.authenticationStatus = authenticationStatus
        self.overcurrentCount = overcurrentCount
        self.plugEventCount = plugEventCount
        self.fwVersion = fwVersion
    }
}

public struct PowerSourceSnapshot: Sendable, Codable, Hashable, Identifiable {
    public var id: String { "\(name)-\(priority ?? 0)" }
    public let name: String
    public let priority: Int?
    public let optionsSummary: [String]
    public let winningOption: String?

    public init(name: String, priority: Int? = nil, optionsSummary: [String] = [], winningOption: String? = nil) {
        self.name = name
        self.priority = priority
        self.optionsSummary = optionsSummary
        self.winningOption = winningOption
    }
}

public struct PinConfigurationSnapshot: Sendable, Codable, Hashable {
    public let tx1: String
    public let tx2: String
    public let rx1: String
    public let rx2: String
    public let sbu1: String
    public let sbu2: String

    public init(tx1: String, tx2: String, rx1: String, rx2: String, sbu1: String, sbu2: String) {
        self.tx1 = tx1
        self.tx2 = tx2
        self.rx1 = rx1
        self.rx2 = rx2
        self.sbu1 = sbu1
        self.sbu2 = sbu2
    }
}

// MARK: - Port Controller & FED

public struct PortControllerSnapshot: Sendable, Codable, Identifiable, Hashable {
    public var id: Int { portIndex }
    public let portIndex: Int
    public let rawPDOs: [UInt32]
    public let decodedPDOs: [DecodedPDO]
    public let nPDOs: Int
    public let nEprPDOs: Int
    public let activeContractRdoRaw: UInt32
    public let activeContractRdo: DecodedRDO?
    public let capMismatch: Int
    public let hardResetCount: Int
    public let shortDetectCount: Int
    public let electionFailReason: Int
    public let loserReason: Int
    public let i2cErrCount: Int
    public let srdoRejectCount: Int
    public let srdyRejectCount: Int
    public let fwVersion: UInt32
    public let attachCount: Int
    public let detachCount: Int
    public let maxPowerMw: Int
    public let fetStatus: Int
    public let pdState: Int
    public let dnState: Int
    public let srcTypes: Int
    public let pwrRoleSwapCount: Int
    public let pwrRoleSwapFailCount: Int
    public let dataRoleSwapCount: Int
    public let dataRoleSwapFailCount: Int
    public let vdoFailCount: Int
    public let inpFetEnFailCount: Int
    public let hvEnRecoveryCount: Int
    public let stuckCmdCount: Int

    public init(
        portIndex: Int,
        rawPDOs: [UInt32],
        decodedPDOs: [DecodedPDO],
        nPDOs: Int,
        nEprPDOs: Int,
        activeContractRdoRaw: UInt32,
        activeContractRdo: DecodedRDO?,
        capMismatch: Int = 0,
        hardResetCount: Int = 0,
        shortDetectCount: Int = 0,
        electionFailReason: Int = 0,
        loserReason: Int = 0,
        i2cErrCount: Int = 0,
        srdoRejectCount: Int = 0,
        srdyRejectCount: Int = 0,
        fwVersion: UInt32 = 0,
        attachCount: Int = 0,
        detachCount: Int = 0,
        maxPowerMw: Int = 0,
        fetStatus: Int = 0,
        pdState: Int = 0,
        dnState: Int = 0,
        srcTypes: Int = 0,
        pwrRoleSwapCount: Int = 0,
        pwrRoleSwapFailCount: Int = 0,
        dataRoleSwapCount: Int = 0,
        dataRoleSwapFailCount: Int = 0,
        vdoFailCount: Int = 0,
        inpFetEnFailCount: Int = 0,
        hvEnRecoveryCount: Int = 0,
        stuckCmdCount: Int = 0
    ) {
        self.portIndex = portIndex
        self.rawPDOs = rawPDOs
        self.decodedPDOs = decodedPDOs
        self.nPDOs = nPDOs
        self.nEprPDOs = nEprPDOs
        self.activeContractRdoRaw = activeContractRdoRaw
        self.activeContractRdo = activeContractRdo
        self.capMismatch = capMismatch
        self.hardResetCount = hardResetCount
        self.shortDetectCount = shortDetectCount
        self.electionFailReason = electionFailReason
        self.loserReason = loserReason
        self.i2cErrCount = i2cErrCount
        self.srdoRejectCount = srdoRejectCount
        self.srdyRejectCount = srdyRejectCount
        self.fwVersion = fwVersion
        self.attachCount = attachCount
        self.detachCount = detachCount
        self.maxPowerMw = maxPowerMw
        self.fetStatus = fetStatus
        self.pdState = pdState
        self.dnState = dnState
        self.srcTypes = srcTypes
        self.pwrRoleSwapCount = pwrRoleSwapCount
        self.pwrRoleSwapFailCount = pwrRoleSwapFailCount
        self.dataRoleSwapCount = dataRoleSwapCount
        self.dataRoleSwapFailCount = dataRoleSwapFailCount
        self.vdoFailCount = vdoFailCount
        self.inpFetEnFailCount = inpFetEnFailCount
        self.hvEnRecoveryCount = hvEnRecoveryCount
        self.stuckCmdCount = stuckCmdCount
    }

    public var isHardwarePowerActive: Bool {
        fetStatus != 0 || pdState > 0
    }

    public var totalFaultCount: Int {
        capMismatch + hardResetCount + shortDetectCount + i2cErrCount + srdoRejectCount + srdyRejectCount
    }
}

public struct FedDetailSnapshot: Sendable, Codable, Identifiable, Hashable {
    public var id: Int { portIndex }
    public let portIndex: Int
    public let pdSpecRevision: Int
    public let dualRolePower: Bool
    public let vendorID: UInt16
    public let productID: UInt16
    public let portPowerRole: Int
    public let pwrPolicySt: Int
    public let externalConnected: Bool

    public init(
        portIndex: Int,
        pdSpecRevision: Int,
        dualRolePower: Bool,
        vendorID: UInt16,
        productID: UInt16,
        portPowerRole: Int,
        pwrPolicySt: Int,
        externalConnected: Bool
    ) {
        self.portIndex = portIndex
        self.pdSpecRevision = pdSpecRevision
        self.dualRolePower = dualRolePower
        self.vendorID = vendorID
        self.productID = productID
        self.portPowerRole = portPowerRole
        self.pwrPolicySt = pwrPolicySt
        self.externalConnected = externalConnected
    }
}

// MARK: - Telemetry, SMC & Charger Hardware Health

public struct LivePowerTelemetry: Sendable, Codable, Hashable {
    public let systemVoltageInMv: Int?
    public let systemCurrentInMa: Int?
    public let systemPowerInMw: Int?
    public let systemLoadMw: Int?
    public let systemEffectiveTotalLoadMw: Int?
    public let batteryPowerMw: Int?
    public let adapterEfficiencyLossMw: Int?
    public let wallEnergyEstimateMw: Int?
    public let ipdInputPowerMw: Int?
    public let ipdInputVoltageMv: Int?
    public let ipdInputCurrentMa: Int?
    public let chargerVbusMv: Int?
    public let chargerIbusMa: Int?
    public let chargerPowerMw: Int?
    public let chargingVoltageMv: Int?
    public let chargingCurrentMa: Int?
    public let chargerEfficiencyPct: Double?
    public let chargerAccumulatedEfficiencyPct: Double?
    public let accumulatedWallEnergyRaw: Int64?
    public let accumulatedSystemEnergyRaw: Int64?
    public let accumulatedAdapterLossRaw: Int64?
    public let powerTelemetryErrorCount: Int?

    public static let empty = LivePowerTelemetry(
        systemVoltageInMv: nil, systemCurrentInMa: nil, systemPowerInMw: nil,
        systemLoadMw: nil, systemEffectiveTotalLoadMw: nil, batteryPowerMw: nil,
        adapterEfficiencyLossMw: nil, wallEnergyEstimateMw: nil, ipdInputPowerMw: nil,
        ipdInputVoltageMv: nil, ipdInputCurrentMa: nil, chargerVbusMv: nil,
        chargerIbusMa: nil, chargerPowerMw: nil, chargingVoltageMv: nil,
        chargingCurrentMa: nil, chargerEfficiencyPct: nil, chargerAccumulatedEfficiencyPct: nil,
        accumulatedWallEnergyRaw: nil, accumulatedSystemEnergyRaw: nil,
        accumulatedAdapterLossRaw: nil, powerTelemetryErrorCount: nil
    )

    public init(
        systemVoltageInMv: Int? = nil,
        systemCurrentInMa: Int? = nil,
        systemPowerInMw: Int? = nil,
        systemLoadMw: Int? = nil,
        systemEffectiveTotalLoadMw: Int? = nil,
        batteryPowerMw: Int? = nil,
        adapterEfficiencyLossMw: Int? = nil,
        wallEnergyEstimateMw: Int? = nil,
        ipdInputPowerMw: Int? = nil,
        ipdInputVoltageMv: Int? = nil,
        ipdInputCurrentMa: Int? = nil,
        chargerVbusMv: Int? = nil,
        chargerIbusMa: Int? = nil,
        chargerPowerMw: Int? = nil,
        chargingVoltageMv: Int? = nil,
        chargingCurrentMa: Int? = nil,
        chargerEfficiencyPct: Double? = nil,
        chargerAccumulatedEfficiencyPct: Double? = nil,
        accumulatedWallEnergyRaw: Int64? = nil,
        accumulatedSystemEnergyRaw: Int64? = nil,
        accumulatedAdapterLossRaw: Int64? = nil,
        powerTelemetryErrorCount: Int? = nil
    ) {
        self.systemVoltageInMv = systemVoltageInMv
        self.systemCurrentInMa = systemCurrentInMa
        self.systemPowerInMw = systemPowerInMw
        self.systemLoadMw = systemLoadMw
        self.systemEffectiveTotalLoadMw = systemEffectiveTotalLoadMw
        self.batteryPowerMw = batteryPowerMw
        self.adapterEfficiencyLossMw = adapterEfficiencyLossMw
        self.wallEnergyEstimateMw = wallEnergyEstimateMw
        self.ipdInputPowerMw = ipdInputPowerMw
        self.ipdInputVoltageMv = ipdInputVoltageMv
        self.ipdInputCurrentMa = ipdInputCurrentMa
        self.chargerVbusMv = chargerVbusMv
        self.chargerIbusMa = chargerIbusMa
        self.chargerPowerMw = chargerPowerMw
        self.chargingVoltageMv = chargingVoltageMv
        self.chargingCurrentMa = chargingCurrentMa
        self.chargerEfficiencyPct = chargerEfficiencyPct
        self.chargerAccumulatedEfficiencyPct = chargerAccumulatedEfficiencyPct
        self.accumulatedWallEnergyRaw = accumulatedWallEnergyRaw
        self.accumulatedSystemEnergyRaw = accumulatedSystemEnergyRaw
        self.accumulatedAdapterLossRaw = accumulatedAdapterLossRaw
        self.powerTelemetryErrorCount = powerTelemetryErrorCount
    }
}

public struct SMCSensorSnapshot: Sendable, Codable, Hashable {
    public let available: Bool
    public let batteryTemp0C: Double?
    public let batteryTemp1C: Double?
    public let batteryTemp2C: Double?
    public let dcInWatts: Double?
    public let systemTotalWatts: Double?
    public let dcInVolts: Double?
    public let dcInAmps: Double?
    public let bank1Volts: Double?
    public let bank2Volts: Double?
    public let bank3Volts: Double?
    public let chieRaw: UInt8?
    public let aclcRaw: UInt8?
    public let ch0rRaw: UInt32?

    public static let unavailable = SMCSensorSnapshot(
        available: false, batteryTemp0C: nil, batteryTemp1C: nil, batteryTemp2C: nil,
        dcInWatts: nil, systemTotalWatts: nil, dcInVolts: nil, dcInAmps: nil,
        bank1Volts: nil, bank2Volts: nil, bank3Volts: nil,
        chieRaw: nil, aclcRaw: nil, ch0rRaw: nil
    )

    public init(
        available: Bool,
        batteryTemp0C: Double? = nil,
        batteryTemp1C: Double? = nil,
        batteryTemp2C: Double? = nil,
        dcInWatts: Double? = nil,
        systemTotalWatts: Double? = nil,
        dcInVolts: Double? = nil,
        dcInAmps: Double? = nil,
        bank1Volts: Double? = nil,
        bank2Volts: Double? = nil,
        bank3Volts: Double? = nil,
        chieRaw: UInt8? = nil,
        aclcRaw: UInt8? = nil,
        ch0rRaw: UInt32? = nil
    ) {
        self.available = available
        self.batteryTemp0C = batteryTemp0C
        self.batteryTemp1C = batteryTemp1C
        self.batteryTemp2C = batteryTemp2C
        self.dcInWatts = dcInWatts
        self.systemTotalWatts = systemTotalWatts
        self.dcInVolts = dcInVolts
        self.dcInAmps = dcInAmps
        self.bank1Volts = bank1Volts
        self.bank2Volts = bank2Volts
        self.bank3Volts = bank3Volts
        self.chieRaw = chieRaw
        self.aclcRaw = aclcRaw
        self.ch0rRaw = ch0rRaw
    }

    public var batteryTempsC: [Double] {
        [batteryTemp0C, batteryTemp1C, batteryTemp2C].compactMap { $0 }
    }
}

public struct ChargerHardwareHealth: Sendable, Codable, Hashable {
    public let slowChargingReason: UInt32
    public let chargerInhibitReason: UInt32
    public let notChargingReason: UInt32
    public let hwIlimBackoffReason: UInt32
    public let resetCounter: Int
    public let timeChargingThermallyLimitedSec: Int

    public static let empty = ChargerHardwareHealth(
        slowChargingReason: 0, chargerInhibitReason: 0, notChargingReason: 0,
        hwIlimBackoffReason: 0, resetCounter: 0, timeChargingThermallyLimitedSec: 0
    )

    public init(
        slowChargingReason: UInt32 = 0,
        chargerInhibitReason: UInt32 = 0,
        notChargingReason: UInt32 = 0,
        hwIlimBackoffReason: UInt32 = 0,
        resetCounter: Int = 0,
        timeChargingThermallyLimitedSec: Int = 0
    ) {
        self.slowChargingReason = slowChargingReason
        self.chargerInhibitReason = chargerInhibitReason
        self.notChargingReason = notChargingReason
        self.hwIlimBackoffReason = hwIlimBackoffReason
        self.resetCounter = resetCounter
        self.timeChargingThermallyLimitedSec = timeChargingThermallyLimitedSec
    }
}

// MARK: - Battery Deep Telemetry

public struct BatteryDeepSnapshot: Sendable, Codable, Hashable {
    public let socMacOS: Int
    public let socHardware: Int?
    public let designCapacityMah: Int
    public let nominalChargeCapacityMah: Int?
    public let rawMaxCapacityMah: Int
    public let rawCurrentCapacityMah: Int
    public let voltageMv: Int?
    public let amperageMa: Int?
    public let instantAmperageMa: Int?
    public let batteryPowerMw: Int?
    public let cycleCount: Int
    public let designCycleCount: Int?
    public let temperatureC: Double?
    public let virtualTemperatureC: Double?
    public let idealCRate: Double?
    public let deviceName: String?
    public let serialNumber: String?
    public let chemID: Int?
    public let gasGaugeFirmwareVersion: Int?
    public let cellVendor: String?
    public let manufactureDate: String?
    public let dateOfFirstUse: String?
    public let dailyMinSoc: Int?
    public let dailyMaxSoc: Int?
    public let cellDisconnectCount: Int?
    public let permanentFailureStatus: Int?
    public let faultType: Int?
    public let shutdownReason: Int?
    public let timeRemainingMin: Int?
    public let avgTimeToFullMin: Int?
    public let avgTimeToEmptyMin: Int?
    public let trueRemainingCapacityMah: Int?
    public let absoluteCapacityMah: Int?
    public let bootVoltageMv: Int?
    public let fullyCharged: Bool?
    public let externalChargeCapable: Bool?
    public let atCriticalLevel: Bool?
    public let hasDeadBatteryBootData: Bool?
    public let banks: [BatteryBankSnapshot]
    public let lifetime: BatteryLifetimeSnapshot?

    public static let empty = BatteryDeepSnapshot(
        socMacOS: 0, socHardware: nil, designCapacityMah: 0, nominalChargeCapacityMah: nil,
        rawMaxCapacityMah: 0, rawCurrentCapacityMah: 0, voltageMv: nil, amperageMa: nil,
        instantAmperageMa: nil, batteryPowerMw: nil, cycleCount: 0, designCycleCount: nil, temperatureC: nil,
        virtualTemperatureC: nil, idealCRate: nil, deviceName: nil, serialNumber: nil,
        chemID: nil, gasGaugeFirmwareVersion: nil, cellVendor: nil, manufactureDate: nil,
        dateOfFirstUse: nil, dailyMinSoc: nil, dailyMaxSoc: nil, cellDisconnectCount: nil,
        permanentFailureStatus: nil, faultType: nil, shutdownReason: nil, timeRemainingMin: nil,
        avgTimeToFullMin: nil, avgTimeToEmptyMin: nil, trueRemainingCapacityMah: nil,
        absoluteCapacityMah: nil, bootVoltageMv: nil, fullyCharged: nil,
        externalChargeCapable: nil, atCriticalLevel: nil, hasDeadBatteryBootData: nil,
        banks: [], lifetime: nil
    )

    public init(
        socMacOS: Int,
        socHardware: Int? = nil,
        designCapacityMah: Int,
        nominalChargeCapacityMah: Int? = nil,
        rawMaxCapacityMah: Int,
        rawCurrentCapacityMah: Int,
        voltageMv: Int? = nil,
        amperageMa: Int? = nil,
        instantAmperageMa: Int? = nil,
        batteryPowerMw: Int? = nil,
        cycleCount: Int,
        designCycleCount: Int? = nil,
        temperatureC: Double? = nil,
        virtualTemperatureC: Double? = nil,
        idealCRate: Double? = nil,
        deviceName: String? = nil,
        serialNumber: String? = nil,
        chemID: Int? = nil,
        gasGaugeFirmwareVersion: Int? = nil,
        cellVendor: String? = nil,
        manufactureDate: String? = nil,
        dateOfFirstUse: String? = nil,
        dailyMinSoc: Int? = nil,
        dailyMaxSoc: Int? = nil,
        cellDisconnectCount: Int? = nil,
        permanentFailureStatus: Int? = nil,
        faultType: Int? = nil,
        shutdownReason: Int? = nil,
        timeRemainingMin: Int? = nil,
        avgTimeToFullMin: Int? = nil,
        avgTimeToEmptyMin: Int? = nil,
        trueRemainingCapacityMah: Int? = nil,
        absoluteCapacityMah: Int? = nil,
        bootVoltageMv: Int? = nil,
        fullyCharged: Bool? = nil,
        externalChargeCapable: Bool? = nil,
        atCriticalLevel: Bool? = nil,
        hasDeadBatteryBootData: Bool? = nil,
        banks: [BatteryBankSnapshot] = [],
        lifetime: BatteryLifetimeSnapshot? = nil
    ) {
        self.socMacOS = socMacOS
        self.socHardware = socHardware
        self.designCapacityMah = designCapacityMah
        self.nominalChargeCapacityMah = nominalChargeCapacityMah
        self.rawMaxCapacityMah = rawMaxCapacityMah
        self.rawCurrentCapacityMah = rawCurrentCapacityMah
        self.voltageMv = voltageMv
        self.amperageMa = amperageMa
        self.instantAmperageMa = instantAmperageMa
        self.batteryPowerMw = batteryPowerMw
        self.cycleCount = cycleCount
        self.designCycleCount = designCycleCount
        self.temperatureC = temperatureC
        self.virtualTemperatureC = virtualTemperatureC
        self.idealCRate = idealCRate
        self.deviceName = deviceName
        self.serialNumber = serialNumber
        self.chemID = chemID
        self.gasGaugeFirmwareVersion = gasGaugeFirmwareVersion
        self.cellVendor = cellVendor
        self.manufactureDate = manufactureDate
        self.dateOfFirstUse = dateOfFirstUse
        self.dailyMinSoc = dailyMinSoc
        self.dailyMaxSoc = dailyMaxSoc
        self.cellDisconnectCount = cellDisconnectCount
        self.permanentFailureStatus = permanentFailureStatus
        self.faultType = faultType
        self.shutdownReason = shutdownReason
        self.timeRemainingMin = timeRemainingMin
        self.avgTimeToFullMin = avgTimeToFullMin
        self.avgTimeToEmptyMin = avgTimeToEmptyMin
        self.trueRemainingCapacityMah = trueRemainingCapacityMah
        self.absoluteCapacityMah = absoluteCapacityMah
        self.bootVoltageMv = bootVoltageMv
        self.fullyCharged = fullyCharged
        self.externalChargeCapable = externalChargeCapable
        self.atCriticalLevel = atCriticalLevel
        self.hasDeadBatteryBootData = hasDeadBatteryBootData
        self.banks = banks
        self.lifetime = lifetime
    }

    public var healthPercent: Double {
        guard designCapacityMah > 0 else { return 0 }
        let usable = nominalChargeCapacityMah ?? rawMaxCapacityMah
        return min(100.0, (Double(usable) / Double(designCapacityMah)) * 100.0)
    }

    public var cellImbalanceMv: Int? {
        let volts = banks.compactMap { $0.cellVoltageMv }
        guard volts.count >= 2, let hi = volts.max(), let lo = volts.min() else { return nil }
        return hi - lo
    }

    public var fullPackWh: Double {
        // Use nominal series voltage (3.8V per cell bank) rather than live SoC-dependent voltage
        // so C-rate and charge ETA stay stable across 0-100% SoC.
        let nominalV = banks.isEmpty ? 11.4 : Double(banks.count) * 3.8
        let usableMah = max(0, nominalChargeCapacityMah ?? rawMaxCapacityMah)
        return (Double(usableMah) / 1000.0) * nominalV
    }
}

public struct BatteryBankSnapshot: Sendable, Codable, Identifiable, Hashable {
    public var id: Int { bankIndex }
    public let bankIndex: Int
    public let cellVoltageMv: Int?
    public let qmaxMah: Int?
    public let weightedRaMOhm: Int?
    public let chemicalWeightedRaMOhm: Int?
    public let raTableMOhm: [Int]
    public let timeAtHighSocSec: Int?

    public init(
        bankIndex: Int,
        cellVoltageMv: Int? = nil,
        qmaxMah: Int? = nil,
        weightedRaMOhm: Int? = nil,
        chemicalWeightedRaMOhm: Int? = nil,
        raTableMOhm: [Int] = [],
        timeAtHighSocSec: Int? = nil
    ) {
        self.bankIndex = bankIndex
        self.cellVoltageMv = cellVoltageMv
        self.qmaxMah = qmaxMah
        self.weightedRaMOhm = weightedRaMOhm
        self.chemicalWeightedRaMOhm = chemicalWeightedRaMOhm
        self.raTableMOhm = raTableMOhm
        self.timeAtHighSocSec = timeAtHighSocSec
    }
}

public struct BatteryLifetimeSnapshot: Sendable, Codable, Hashable {
    public let totalOperatingTimeMin: Int?
    public let minTempC: Double?
    public let avgTempC: Double?
    public let maxTempC: Double?
    public let maxChargeCurrentMa: Int?
    public let maxDischargeCurrentMa: Int?
    public let maxPackVoltageMv: Int?
    public let minPackVoltageMv: Int?

    public init(
        totalOperatingTimeMin: Int? = nil,
        minTempC: Double? = nil,
        avgTempC: Double? = nil,
        maxTempC: Double? = nil,
        maxChargeCurrentMa: Int? = nil,
        maxDischargeCurrentMa: Int? = nil,
        maxPackVoltageMv: Int? = nil,
        minPackVoltageMv: Int? = nil
    ) {
        self.totalOperatingTimeMin = totalOperatingTimeMin
        self.minTempC = minTempC
        self.avgTempC = avgTempC
        self.maxTempC = maxTempC
        self.maxChargeCurrentMa = maxChargeCurrentMa
        self.maxDischargeCurrentMa = maxDischargeCurrentMa
        self.maxPackVoltageMv = maxPackVoltageMv
        self.minPackVoltageMv = minPackVoltageMv
    }
}

// MARK: - System Power Diagnostics & Raw Registry

public struct PowerAssertionInfo: Sendable, Codable, Identifiable, Hashable {
    public var id: String { "\(pid)-\(assertionType)-\(assertionName)" }
    public let pid: Int32
    public let processName: String
    public let assertionType: String
    public let assertionName: String
    public let level: Int

    public init(pid: Int32, processName: String, assertionType: String, assertionName: String, level: Int = 255) {
        self.pid = pid
        self.processName = processName
        self.assertionType = assertionType
        self.assertionName = assertionName
        self.level = level
    }
}

public enum ThermalPressureLevel: String, Sendable, Codable, CaseIterable {
    case nominal = "Nominal"
    case fair = "Fair"
    case serious = "Serious"
    case critical = "Critical"
}

public struct RawRegistryEntry: Sendable, Codable, Identifiable, Hashable {
    public var id: String { "\(source)::\(key)" }
    public let source: String
    public let key: String
    public let value: String

    public init(source: String, key: String, value: String) {
        self.source = source
        self.key = key
        self.value = value
    }
}
