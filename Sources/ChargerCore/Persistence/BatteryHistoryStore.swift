import Foundation

public struct BatteryHealthForecast: Sendable, Codable, Hashable {
    public let cyclesTo80: Int
    public let wearPercentPer100Cycles: Double
    public let estimatedMonthsTo80: Double?
    public let projected80Date: Date?

    public init(
        cyclesTo80: Int,
        wearPercentPer100Cycles: Double,
        estimatedMonthsTo80: Double? = nil,
        projected80Date: Date? = nil
    ) {
        self.cyclesTo80 = cyclesTo80
        self.wearPercentPer100Cycles = wearPercentPer100Cycles
        self.estimatedMonthsTo80 = estimatedMonthsTo80
        self.projected80Date = projected80Date
    }
}

/// Persists daily battery health snapshots (`battery-history.json`) for long-term wear tracking.
public final class BatteryHistoryStore: @unchecked Sendable {
    private let fileURL: URL
    public private(set) var entries: [BatteryHealthHistoryEntry] = []
    public private(set) var diskWriteCount: Int = 0

    public init(directoryURL: URL? = nil) {
        let dir = directoryURL ?? ChargerProfileStore.defaultDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("battery-history.json")
        load()
    }

    @discardableResult
    public func recordDaily(snapshot: ChargerSnapshot, avgWeightedRaMOhm: Double?) -> BatteryHealthHistoryEntry? {
        let bat = snapshot.battery
        guard bat.designCapacityMah > 0, bat.rawMaxCapacityMah > 0 else { return nil }

        let comps = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: snapshot.timestamp)
        let today = String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)

        let entry = BatteryHealthHistoryEntry(
            dateString: today,
            cycleCount: bat.cycleCount,
            maxCapacityMah: bat.nominalChargeCapacityMah ?? bat.rawMaxCapacityMah,
            designCapacityMah: bat.designCapacityMah,
            healthPercent: bat.healthPercent,
            avgWeightedRaMOhm: avgWeightedRaMOhm
        )

        if let idx = entries.firstIndex(where: { $0.dateString == today }) {
            let prev = entries[idx]
            let unchanged = prev.cycleCount == entry.cycleCount
                && prev.maxCapacityMah == entry.maxCapacityMah
                && prev.designCapacityMah == entry.designCapacityMah
                && Int((prev.healthPercent * 10).rounded()) == Int((entry.healthPercent * 10).rounded())
                && prev.avgWeightedRaMOhm.map({ Int($0.rounded()) }) == entry.avgWeightedRaMOhm.map({ Int($0.rounded()) })
            entries[idx] = entry
            if !unchanged {
                save()
            }
        } else {
            entries.append(entry)
            entries.sort { $0.dateString < $1.dateString }
            if entries.count > 730 {
                entries.removeFirst(entries.count - 730)
            }
            save()
        }
        return entry
    }

    /// Estimates remaining cycles to 80% health using logged wear slope when sufficient history exists,
    /// falling back to lifetime average wear per cycle otherwise.
    public func estimatedCyclesTo80Percent(currentCycleCount: Int, currentHealthPercent: Double) -> Int? {
        guard currentHealthPercent > 80.0, currentCycleCount > 10 else { return nil }
        let remainingHealth = currentHealthPercent - 80.0

        // Prefer observed historical slope when we have at least 2 daily records spanning >= 5 cycles with wear
        if entries.count >= 2,
           let earliest = entries.first,
           let latest = entries.last {
            let deltaCycles = latest.cycleCount - earliest.cycleCount
            let deltaHealth = earliest.healthPercent - latest.healthPercent
            if deltaCycles >= 5 && deltaHealth >= 0.3 {
                let slopePerCycle = deltaHealth / Double(deltaCycles)
                if slopePerCycle > 0.001 {
                    return Int((remainingHealth / slopePerCycle).rounded())
                }
            }
        }

        let lostSoFar = max(0.5, 100.0 - currentHealthPercent)
        let lossPerCycle = lostSoFar / Double(currentCycleCount)
        guard lossPerCycle > 0.001 else { return nil }
        return Int((remainingHealth / lossPerCycle).rounded())
    }

    /// Computes wear rate (%/100 cycles) and projected calendar date to reach 80% AppleCare threshold.
    public func forecastTo80Percent(
        currentCycleCount: Int,
        currentHealthPercent: Double,
        now: Date = Date()
    ) -> BatteryHealthForecast? {
        guard let cyclesTo80 = estimatedCyclesTo80Percent(
            currentCycleCount: currentCycleCount,
            currentHealthPercent: currentHealthPercent
        ), cyclesTo80 > 0 else {
            return nil
        }

        let remainingHealth = max(0.1, currentHealthPercent - 80.0)
        let wearPer100 = (remainingHealth / Double(cyclesTo80)) * 100.0

        // Estimate cycles per day from history spanning >= 7 days & >= 2 cycles
        var estMonths: Double?
        var projDate: Date?
        if entries.count >= 2, let first = entries.first, let last = entries.last {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyy-MM-dd"
            if let d0 = fmt.date(from: first.dateString),
               let d1 = fmt.date(from: last.dateString) {
                let days = d1.timeIntervalSince(d0) / 86400.0
                let dCycles = last.cycleCount - first.cycleCount
                if days >= 7 && dCycles >= 2 {
                    let cyclesPerDay = Double(dCycles) / days
                    let daysRemaining = Double(cyclesTo80) / cyclesPerDay
                    let cappedDays = min(3650.0, max(1.0, daysRemaining))
                    estMonths = cappedDays / 30.4375
                    projDate = now.addingTimeInterval(cappedDays * 86400.0)
                }
            }
        }

        return BatteryHealthForecast(
            cyclesTo80: cyclesTo80,
            wearPercentPer100Cycles: wearPer100,
            estimatedMonthsTo80: estMonths,
            projected80Date: projDate
        )
    }

    /// Exports logged battery health history as RFC-4180 CSV.
    public func exportCSV() -> String {
        var rows = ["Date,CycleCount,MaxCapacityMah,DesignCapacityMah,HealthPercent,AvgWeightedRaMOhm"]
        for e in entries {
            let ra = e.avgWeightedRaMOhm.map { String(format: "%.1f", $0) } ?? ""
            rows.append(String(
                format: "%@,%d,%d,%d,%.2f,%@",
                e.dateString, e.cycleCount, e.maxCapacityMah, e.designCapacityMah, e.healthPercent, ra
            ))
        }
        return rows.joined(separator: "\n")
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([BatteryHealthHistoryEntry].self, from: data) else {
            entries = []
            return
        }
        entries = decoded
    }

    private func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
            diskWriteCount += 1
        }
    }
}
