import Foundation

public enum TelemetryEventCategory: String, Sendable, Codable, CaseIterable {
    case connection = "Connection"
    case negotiation = "Negotiation"
    case fault = "Fault"
    case thermal = "Thermal"
    case limiter = "Limiter"

    public var localizedLabel: String {
        L10n.tr(rawValue)
    }
}

public struct TelemetryEvent: Sendable, Codable, Identifiable, Hashable {
    public let id: UUID
    public let timestamp: Date
    public let category: TelemetryEventCategory
    public let title: String
    public let detail: String
    public let severity: String // "info", "warning", "critical"

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        category: TelemetryEventCategory,
        title: String,
        detail: String,
        severity: String = "info"
    ) {
        self.id = id
        self.timestamp = timestamp
        self.category = category
        self.title = title
        self.detail = detail
        self.severity = severity
    }
}

public final class SessionEventTracker: @unchecked Sendable {
    public private(set) var events: [TelemetryEvent] = []
    private let maxEvents = 300

    private var lastConnected: Bool?
    private var lastWatts: Int?
    private var lastRdoRaw: UInt32?
    private var lastFaultCount: Int?
    private var lastThermal: ThermalPressureLevel?

    public init() {}

    public func clear() {
        events.removeAll()
    }

    public func appendCustom(category: TelemetryEventCategory, title: String, detail: String, severity: String = "info") {
        append(TelemetryEvent(category: category, title: title, detail: detail, severity: severity))
    }

    @discardableResult
    public func ingest(_ snapshot: ChargerSnapshot) -> [TelemetryEvent] {
        var emitted: [TelemetryEvent] = []

        if let prevConn = lastConnected, prevConn != snapshot.isExternalConnected {
            let ev = TelemetryEvent(
                timestamp: snapshot.timestamp,
                category: .connection,
                title: snapshot.isExternalConnected ? L10n.tr("Charger Connected") : L10n.tr("Charger Disconnected"),
                detail: snapshot.isExternalConnected
                    ? L10n.tr("%@ (%d W)", snapshot.adapter?.displayTitle ?? L10n.tr("External Power"), snapshot.adapter?.watts ?? 0)
                    : L10n.tr("Switched to battery power (%d%% SoC)", snapshot.battery.socMacOS),
                severity: "info"
            )
            emitted.append(ev)
        }
        lastConnected = snapshot.isExternalConnected

        let curWatts = snapshot.adapter?.watts ?? 0
        if snapshot.isExternalConnected, let prevW = lastWatts, prevW > 0, curWatts > 0, abs(prevW - curWatts) >= 5 {
            let ev = TelemetryEvent(
                timestamp: snapshot.timestamp,
                category: .negotiation,
                title: curWatts < prevW ? L10n.tr("Wattage Drop / Multi-Port Split") : L10n.tr("Wattage Stepped Up"),
                detail: L10n.tr("Negotiated power changed from %d W → %d W.", prevW, curWatts),
                severity: curWatts < prevW ? "warning" : "info"
            )
            emitted.append(ev)
        }
        lastWatts = curWatts

        let curRdo = snapshot.activePortController?.activeContractRdoRaw ?? 0
        if snapshot.isExternalConnected, let prevRdo = lastRdoRaw, prevRdo != 0, curRdo != 0, prevRdo != curRdo {
            let ev = TelemetryEvent(
                timestamp: snapshot.timestamp,
                category: .negotiation,
                title: L10n.tr("USB-PD Contract Renegotiated"),
                detail: L10n.tr("Active RDO changed 0x%08X → 0x%08X.", prevRdo, curRdo),
                severity: "info"
            )
            emitted.append(ev)
        }
        lastRdoRaw = curRdo

        let faults = snapshot.activePortController?.totalFaultCount ?? 0
        if let prevF = lastFaultCount, faults > prevF {
            let ev = TelemetryEvent(
                timestamp: snapshot.timestamp,
                category: .fault,
                title: L10n.tr("Port Controller Fault Counter Incremented"),
                detail: L10n.tr("Fault counter rose from %d → %d.", prevF, faults),
                severity: "critical"
            )
            emitted.append(ev)
        }
        lastFaultCount = faults

        if let prevT = lastThermal, prevT != snapshot.thermalPressure {
            let sev = (snapshot.thermalPressure == .serious || snapshot.thermalPressure == .critical) ? "warning" : "info"
            let ev = TelemetryEvent(
                timestamp: snapshot.timestamp,
                category: .thermal,
                title: L10n.tr("Thermal Pressure Changed"),
                detail: "\(L10n.tr(prevT.rawValue)) → \(L10n.tr(snapshot.thermalPressure.rawValue))",
                severity: sev
            )
            emitted.append(ev)
        }
        lastThermal = snapshot.thermalPressure

        for ev in emitted {
            append(ev)
        }
        return emitted
    }

    private func append(_ event: TelemetryEvent) {
        events.insert(event, at: 0)
        if events.count > maxEvents {
            events.removeLast(events.count - maxEvents)
        }
    }
}
