import Foundation

// MARK: - Usage History & Sleep Drain (pmset -g log)

public struct UsageHistoryBucket: Sendable, Codable, Identifiable, Hashable {
    public let id: Int
    public let timestamp: Date
    public let socPercent: Int
    public let isOnAC: Bool
    public let hasData: Bool

    public init(id: Int, timestamp: Date, socPercent: Int, isOnAC: Bool, hasData: Bool = true) {
        self.id = id
        self.timestamp = timestamp
        self.socPercent = socPercent
        self.isOnAC = isOnAC
        self.hasData = hasData
    }

    private enum CodingKeys: String, CodingKey {
        case id, timestamp, socPercent, isOnAC, hasData
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        socPercent = try c.decode(Int.self, forKey: .socPercent)
        isOnAC = try c.decode(Bool.self, forKey: .isOnAC)
        hasData = try c.decodeIfPresent(Bool.self, forKey: .hasData) ?? true
    }
}

public struct SleepDrainEvent: Sendable, Codable, Identifiable, Hashable {
    public let id: UUID
    public let sleepStart: Date
    public let wakeEnd: Date
    public let startSoc: Int
    public let endSoc: Int
    public let darkWakeCount: Int
    public let wakeReason: String
    public let darkWakeReasons: [String: Int]

    public init(
        id: UUID = UUID(),
        sleepStart: Date,
        wakeEnd: Date,
        startSoc: Int,
        endSoc: Int,
        darkWakeCount: Int = 0,
        wakeReason: String = "User / System Wake",
        darkWakeReasons: [String: Int] = [:]
    ) {
        self.id = id
        self.sleepStart = sleepStart
        self.wakeEnd = wakeEnd
        self.startSoc = startSoc
        self.endSoc = endSoc
        self.darkWakeCount = darkWakeCount
        self.wakeReason = wakeReason
        self.darkWakeReasons = darkWakeReasons
    }

    private enum CodingKeys: String, CodingKey {
        case id, sleepStart, wakeEnd, startSoc, endSoc, darkWakeCount, wakeReason, darkWakeReasons
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        sleepStart = try c.decode(Date.self, forKey: .sleepStart)
        wakeEnd = try c.decode(Date.self, forKey: .wakeEnd)
        startSoc = try c.decode(Int.self, forKey: .startSoc)
        endSoc = try c.decode(Int.self, forKey: .endSoc)
        darkWakeCount = try c.decode(Int.self, forKey: .darkWakeCount)
        wakeReason = try c.decode(String.self, forKey: .wakeReason)
        darkWakeReasons = try c.decodeIfPresent([String: Int].self, forKey: .darkWakeReasons) ?? [:]
    }

    public var durationHours: Double {
        max(0, wakeEnd.timeIntervalSince(sleepStart) / 3600.0)
    }

    public var drainPercent: Int {
        max(0, startSoc - endSoc)
    }

    public var drainPerHour: Double {
        guard durationHours >= 0.05 else { return 0 }
        return Double(drainPercent) / durationHours
    }

    public func drainWh(fullPackWh: Double) -> Double {
        max(0, fullPackWh) * Double(drainPercent) / 100.0
    }
}

public struct WakeCulpritRank: Sendable, Codable, Identifiable, Hashable {
    public var id: String { reason }
    public let reason: String
    public let count: Int
}

public struct SleepDrainAuditSummary: Sendable, Codable, Hashable {
    public let sessionCount: Int
    public let totalSleepHours: Double
    public let totalDrainPercent: Int
    public let totalDrainWh: Double
    public let averageDrainPerHour: Double
    public let totalDarkWakes: Int
    public let topWakeCulprits: [WakeCulpritRank]

    public static func summarize(_ events: [SleepDrainEvent], fullPackWh: Double) -> SleepDrainAuditSummary {
        let totalHours = events.reduce(0.0) { $0 + $1.durationHours }
        let totalPct = events.reduce(0) { $0 + $1.drainPercent }
        let totalWh = events.reduce(0.0) { $0 + $1.drainWh(fullPackWh: fullPackWh) }
        let totalDark = events.reduce(0) { $0 + $1.darkWakeCount }
        let avgRate = totalHours >= 0.05 ? (Double(totalPct) / totalHours) : 0

        var counts: [String: Int] = [:]
        for ev in events {
            for (reason, c) in ev.darkWakeReasons {
                counts[reason, default: 0] += c
            }
            if !ev.wakeReason.isEmpty && ev.wakeReason != "User / System Wake" && ev.darkWakeReasons.isEmpty {
                counts[ev.wakeReason, default: 0] += 1
            }
        }
        let ranked = counts
            .map { WakeCulpritRank(reason: $0.key, count: $0.value) }
            .sorted { a, b in a.count != b.count ? a.count > b.count : a.reason < b.reason }

        return SleepDrainAuditSummary(
            sessionCount: events.count,
            totalSleepHours: totalHours,
            totalDrainPercent: totalPct,
            totalDrainWh: totalWh,
            averageDrainPerHour: avgRate,
            totalDarkWakes: totalDark,
            topWakeCulprits: Array(ranked.prefix(5))
        )
    }
}

// MARK: - Cable eMarker, USB & Thunderbolt Telemetry

public struct CableEMarkerInfo: Sendable, Codable, Hashable {
    public let portName: String
    public let sopRevision: Int?
    public let hasEMarker: Bool
    public let vendorID: UInt16?
    public let vendorName: String?
    public let xidCertID: UInt32?
    public let productID: UInt16?
    public let isActiveCable: Bool
    public let isOpticalCable: Bool
    public let maxCurrentA: Int
    public let maxVoltageV: Int
    public let maxWatts: Int
    public let ratedSpeedLabel: String
    public let lengthHint: String
    public let rawVDOs: [String]

    public var isUSBIFCertified: Bool {
        (xidCertID ?? 0) != 0
    }

    public init(
        portName: String,
        sopRevision: Int? = nil,
        hasEMarker: Bool = false,
        vendorID: UInt16? = nil,
        vendorName: String? = nil,
        xidCertID: UInt32? = nil,
        productID: UInt16? = nil,
        isActiveCable: Bool = false,
        isOpticalCable: Bool = false,
        maxCurrentA: Int = 3,
        maxVoltageV: Int = 20,
        maxWatts: Int = 60,
        ratedSpeedLabel: String = "USB 2.0 (480 Mbps) / Unmarked",
        lengthHint: String = "Not reported",
        rawVDOs: [String] = []
    ) {
        self.portName = portName
        self.sopRevision = sopRevision
        self.hasEMarker = hasEMarker
        self.vendorID = vendorID
        self.vendorName = vendorName
        self.xidCertID = xidCertID
        self.productID = productID
        self.isActiveCable = isActiveCable
        self.isOpticalCable = isOpticalCable
        self.maxCurrentA = maxCurrentA
        self.maxVoltageV = maxVoltageV
        self.maxWatts = maxWatts
        self.ratedSpeedLabel = ratedSpeedLabel
        self.lengthHint = lengthHint
        self.rawVDOs = rawVDOs
    }
}

public struct ConnectedUSBDevice: Sendable, Codable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let vendorName: String?
    public let portLabel: String
    public let speedLabel: String
    public let speedMbps: Int
    public let busCurrentMa: Int?
    public let isThunderbolt: Bool
    public let bottleneckNote: String?

    public init(
        id: String,
        name: String,
        vendorName: String? = nil,
        portLabel: String,
        speedLabel: String,
        speedMbps: Int,
        busCurrentMa: Int? = nil,
        isThunderbolt: Bool = false,
        bottleneckNote: String? = nil
    ) {
        self.id = id
        self.name = name
        self.vendorName = vendorName
        self.portLabel = portLabel
        self.speedLabel = speedLabel
        self.speedMbps = speedMbps
        self.busCurrentMa = busCurrentMa
        self.isThunderbolt = isThunderbolt
        self.bottleneckNote = bottleneckNote
    }
}

// MARK: - Top Energy Processes, SMC Fans, Accessory Batteries & Power Policy

public struct ProcessEnergyEntry: Sendable, Codable, Identifiable, Hashable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let cpuPercent: Double
    public let memPercent: Double
    public let estimatedWatts: Double
    public let hasSleepAssertion: Bool

    public init(
        pid: Int32,
        name: String,
        cpuPercent: Double,
        memPercent: Double,
        estimatedWatts: Double,
        hasSleepAssertion: Bool = false
    ) {
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.memPercent = memPercent
        self.estimatedWatts = estimatedWatts
        self.hasSleepAssertion = hasSleepAssertion
    }
}

public struct SMCFanReading: Sendable, Codable, Identifiable, Hashable {
    public var id: Int { index }
    public let index: Int
    public let name: String
    public let currentRPM: Double
    public let minRPM: Double
    public let maxRPM: Double
    public let targetRPM: Double?

    public var loadPercent: Double {
        let span = max(1.0, maxRPM - minRPM)
        return min(100.0, max(0.0, ((currentRPM - minRPM) / span) * 100.0))
    }

    public init(index: Int, name: String, currentRPM: Double, minRPM: Double, maxRPM: Double, targetRPM: Double? = nil) {
        self.index = index
        self.name = name
        self.currentRPM = currentRPM
        self.minRPM = minRPM
        self.maxRPM = maxRPM
        self.targetRPM = targetRPM
    }
}

public struct AccessoryBatteryInfo: Sendable, Codable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let transport: String
    public let batteryPercent: Int
    public let vendorID: Int?

    public init(id: String, name: String, transport: String, batteryPercent: Int, vendorID: Int? = nil) {
        self.id = id
        self.name = name
        self.transport = transport
        self.batteryPercent = batteryPercent
        self.vendorID = vendorID
    }
}

public struct SystemPowerPolicy: Sendable, Codable, Hashable {
    public let lowPowerModeBattery: Bool
    public let lowPowerModeAC: Bool
    public let powerNapBattery: Bool
    public let powerNapAC: Bool
    public let hibernateMode: Int
    public let displaySleepBatteryMin: Int
    public let displaySleepACMin: Int
    public let wakeOnNetworkAC: Bool
    public let pmsetTimeRemainingText: String?

    public static let empty = SystemPowerPolicy(
        lowPowerModeBattery: false, lowPowerModeAC: false,
        powerNapBattery: false, powerNapAC: false,
        hibernateMode: 3, displaySleepBatteryMin: 2, displaySleepACMin: 10,
        wakeOnNetworkAC: false, pmsetTimeRemainingText: nil
    )

    public init(
        lowPowerModeBattery: Bool,
        lowPowerModeAC: Bool,
        powerNapBattery: Bool,
        powerNapAC: Bool,
        hibernateMode: Int,
        displaySleepBatteryMin: Int,
        displaySleepACMin: Int,
        wakeOnNetworkAC: Bool,
        pmsetTimeRemainingText: String? = nil
    ) {
        self.lowPowerModeBattery = lowPowerModeBattery
        self.lowPowerModeAC = lowPowerModeAC
        self.powerNapBattery = powerNapBattery
        self.powerNapAC = powerNapAC
        self.hibernateMode = hibernateMode
        self.displaySleepBatteryMin = displaySleepBatteryMin
        self.displaySleepACMin = displaySleepACMin
        self.wakeOnNetworkAC = wakeOnNetworkAC
        self.pmsetTimeRemainingText = pmsetTimeRemainingText
    }
}

// MARK: - Long-Term Battery Degradation History

public struct BatteryHealthHistoryEntry: Sendable, Codable, Identifiable, Hashable {
    public var id: String { dateString }
    public let dateString: String // YYYY-MM-DD
    public let cycleCount: Int
    public let maxCapacityMah: Int
    public let designCapacityMah: Int
    public let healthPercent: Double
    public let avgWeightedRaMOhm: Double?

    public init(
        dateString: String,
        cycleCount: Int,
        maxCapacityMah: Int,
        designCapacityMah: Int,
        healthPercent: Double,
        avgWeightedRaMOhm: Double? = nil
    ) {
        self.dateString = dateString
        self.cycleCount = cycleCount
        self.maxCapacityMah = maxCapacityMah
        self.designCapacityMah = designCapacityMah
        self.healthPercent = healthPercent
        self.avgWeightedRaMOhm = avgWeightedRaMOhm
    }
}

public struct HeatProtectionConfig: Sendable, Codable, Hashable {
    public var enabled: Bool
    public var pauseTempC: Double
    public var resumeTempC: Double

    public init(enabled: Bool = false, pauseTempC: Double = 40.0, resumeTempC: Double = 36.0) {
        self.enabled = enabled
        self.pauseTempC = pauseTempC
        self.resumeTempC = resumeTempC
    }
}

public struct USBHostPortHealth: Sendable, Codable, Identifiable, Hashable {
    public var id: String { portLabel }
    public let portLabel: String
    public let usbCPortNumber: Int
    public let wakeCurrentLimitMa: Int
    public let sleepCurrentLimitMa: Int
    public let connectCount: Int
    public let overcurrentCount: Int
    public let usb3LinkFailureCount: Int
    public let enumerationFailureCount: Int
    public let addressFailureCount: Int
    public let remoteWakeCount: Int
    public let powerStateSummary: String?

    public var maxOutputWatts: Double {
        (Double(wakeCurrentLimitMa) / 1000.0) * 5.0
    }

    public var totalErrorCount: Int {
        overcurrentCount + usb3LinkFailureCount + enumerationFailureCount + addressFailureCount
    }

    public init(
        portLabel: String,
        usbCPortNumber: Int,
        wakeCurrentLimitMa: Int,
        sleepCurrentLimitMa: Int,
        connectCount: Int,
        overcurrentCount: Int,
        usb3LinkFailureCount: Int,
        enumerationFailureCount: Int,
        addressFailureCount: Int,
        remoteWakeCount: Int = 0,
        powerStateSummary: String? = nil
    ) {
        self.portLabel = portLabel
        self.usbCPortNumber = usbCPortNumber
        self.wakeCurrentLimitMa = wakeCurrentLimitMa
        self.sleepCurrentLimitMa = sleepCurrentLimitMa
        self.connectCount = connectCount
        self.overcurrentCount = overcurrentCount
        self.usb3LinkFailureCount = usb3LinkFailureCount
        self.enumerationFailureCount = enumerationFailureCount
        self.addressFailureCount = addressFailureCount
        self.remoteWakeCount = remoteWakeCount
        self.powerStateSummary = powerStateSummary
    }
}

public struct ExtendedSystemTelemetry: Sendable, Codable, Hashable {
    public let usageHistory: [UsageHistoryBucket]
    public let sleepDrainEvents: [SleepDrainEvent]
    public let cableEMarkers: [CableEMarkerInfo]
    public let connectedDevices: [ConnectedUSBDevice]
    public let usbHostPorts: [USBHostPortHealth]
    public let topProcesses: [ProcessEnergyEntry]
    public let fans: [SMCFanReading]
    public let smcBatteryRailWatts: Double?
    public let subsystemPower: SubsystemPowerBreakdown?
    public let accessoryBatteries: [AccessoryBatteryInfo]
    public let powerPolicy: SystemPowerPolicy

    public static let empty = ExtendedSystemTelemetry(
        usageHistory: [], sleepDrainEvents: [], cableEMarkers: [],
        connectedDevices: [], usbHostPorts: [], topProcesses: [], fans: [],
        smcBatteryRailWatts: nil, subsystemPower: nil, accessoryBatteries: [], powerPolicy: .empty
    )

    public init(
        usageHistory: [UsageHistoryBucket] = [],
        sleepDrainEvents: [SleepDrainEvent] = [],
        cableEMarkers: [CableEMarkerInfo] = [],
        connectedDevices: [ConnectedUSBDevice] = [],
        usbHostPorts: [USBHostPortHealth] = [],
        topProcesses: [ProcessEnergyEntry] = [],
        fans: [SMCFanReading] = [],
        smcBatteryRailWatts: Double? = nil,
        subsystemPower: SubsystemPowerBreakdown? = nil,
        accessoryBatteries: [AccessoryBatteryInfo] = [],
        powerPolicy: SystemPowerPolicy = .empty
    ) {
        self.usageHistory = usageHistory
        self.sleepDrainEvents = sleepDrainEvents
        self.cableEMarkers = cableEMarkers
        self.connectedDevices = connectedDevices
        self.usbHostPorts = usbHostPorts
        self.topProcesses = topProcesses
        self.fans = fans
        self.smcBatteryRailWatts = smcBatteryRailWatts
        self.subsystemPower = subsystemPower
        self.accessoryBatteries = accessoryBatteries
        self.powerPolicy = powerPolicy
    }
}
