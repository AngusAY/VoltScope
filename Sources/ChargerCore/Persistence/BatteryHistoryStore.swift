import Foundation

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
