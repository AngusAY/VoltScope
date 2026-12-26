import Darwin
import Foundation
import IOKit

/// Zero-fork libproc CPU sampler (falls back once to `/bin/ps` on cold start so the very first sample has live %CPU).
private final class LibprocCPUSampler: @unchecked Sendable {
    static let shared = LibprocCPUSampler()

    private let lock = NSLock()
    private var prevSampleTime: UInt64 = 0
    private var prevCpuTicks: [Int32: UInt64] = [:]
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64

    private init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.timebaseNumer = UInt64(max(1, info.numer))
        self.timebaseDenom = UInt64(max(1, info.denom))
    }

    func sampleTopProcesses(
        systemWatts: Double,
        assertions: [PowerAssertionInfo],
        limit: Int
    ) -> [ProcessEnergyEntry]? {
        let maxPids = proc_listallpids(nil, 0)
        guard maxPids > 0 else { return nil }
        var pids = [Int32](repeating: 0, count: Int(maxPids) + 64)
        let bytesReturned = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.stride))
        guard bytesReturned > 0 else { return nil }
        let pidCount = Int(bytesReturned) / MemoryLayout<Int32>.stride

        let nowTicks = mach_continuous_time()
        var currentTicks: [Int32: UInt64] = [:]
        var residentBytes: [Int32: UInt64] = [:]
        currentTicks.reserveCapacity(pidCount)

        let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.stride)
        for i in 0..<pidCount {
            let pid = pids[i]
            guard pid > 0 else { continue }
            var info = proc_taskinfo()
            let res = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, taskInfoSize)
            guard res == taskInfoSize else { continue }
            currentTicks[pid] = info.pti_total_user &+ info.pti_total_system
            residentBytes[pid] = info.pti_resident_size
        }

        lock.lock()
        let prevTime = prevSampleTime
        let prevMap = prevCpuTicks
        prevSampleTime = nowTicks
        prevCpuTicks = currentTicks
        lock.unlock()

        // Cold start: seed baseline and let caller use one-shot /bin/ps so first render isn't empty
        guard prevTime > 0, nowTicks > prevTime else { return nil }
        let wallNs = Double((nowTicks - prevTime) &* timebaseNumer) / Double(timebaseDenom)
        guard wallNs >= 50_000_000 else { return nil } // >= 50ms delta

        let totalMem = Double(max(1, ProcessInfo.processInfo.physicalMemory))
        let assertionPids = Set(assertions.map(\.pid))

        var rows: [(pid: Int32, cpu: Double, mem: Double, name: String)] = []
        for (pid, nowCpu) in currentTicks {
            guard let oldCpu = prevMap[pid], nowCpu >= oldCpu else { continue }
            let deltaCpu = nowCpu - oldCpu
            let cpuNs = Double(deltaCpu &* timebaseNumer) / Double(timebaseDenom)
            let cpuPct = (cpuNs / wallNs) * 100.0
            guard cpuPct >= 0.05 || assertionPids.contains(pid) else { continue }

            var nameBuf = [CChar](repeating: 0, count: 128)
            let nameLen = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            let name: String
            if nameLen > 0 {
                let bytes = nameBuf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                name = String(decoding: bytes, as: UTF8.self)
            } else {
                name = "PID \(pid)"
            }
            let memPct = (Double(residentBytes[pid] ?? 0) / totalMem) * 100.0
            rows.append((pid, cpuPct, memPct, name))
        }

        guard !rows.isEmpty else { return nil }
        rows.sort { $0.cpu > $1.cpu }
        return ProcessAndSystemPowerReader.attributeEstimatedPower(
            rows: Array(rows.prefix(max(limit, 12))),
            systemWatts: systemWatts,
            assertionPids: assertionPids,
            limit: limit
        )
    }
}

/// Reads Top Energy/CPU Processes and Bluetooth/HID Accessory Batteries (zero sudo).
public enum ProcessAndSystemPowerReader {
    fileprivate static func attributeEstimatedPower(
        rows: [(pid: Int32, cpu: Double, mem: Double, name: String)],
        systemWatts: Double,
        assertionPids: Set<Int32>,
        limit: Int
    ) -> [ProcessEnergyEntry] {
        let totalCPU = max(1.0, rows.reduce(0.0) { $0 + $1.cpu })
        // Rough CPU-weighted share of active system power (excludes display/idle baseline).
        let coreCapacityPct = Double(max(1, ProcessInfo.processInfo.activeProcessorCount)) * 40.0
        let loadFactor = min(1.0, totalCPU / coreCapacityPct)
        let activeBudgetW = max(0.0, systemWatts * (0.15 + 0.65 * loadFactor))

        return rows.prefix(limit).map { row in
            let share = row.cpu / totalCPU
            return ProcessEnergyEntry(
                pid: row.pid,
                name: row.name,
                cpuPercent: row.cpu,
                memPercent: row.mem,
                estimatedWatts: activeBudgetW * share,
                hasSleepAssertion: assertionPids.contains(row.pid)
            )
        }
    }

    public static func readTopProcesses(
        systemWatts: Double,
        assertions: [PowerAssertionInfo],
        limit: Int = 8
    ) -> [ProcessEnergyEntry] {
        if let native = LibprocCPUSampler.shared.sampleTopProcesses(
            systemWatts: systemWatts,
            assertions: assertions,
            limit: limit
        ) {
            return native
        }

        // One-shot cold-start fallback so the first frame has immediate %CPU values
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-Arco", "pid,%cpu,%mem,comm"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        let output: String
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            output = String(data: data, encoding: .utf8) ?? ""
        } catch {
            return []
        }

        let assertionPids = Set(assertions.map(\.pid))
        var rawRows: [(pid: Int32, cpu: Double, mem: Double, name: String)] = []

        for line in output.split(separator: "\n").dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let cpu = Double(parts[1]),
                  let mem = Double(parts[2]) else { continue }
            let fullCmd = String(parts[3])
            let displayName = (fullCmd as NSString).lastPathComponent
            if cpu < 0.2 && rawRows.count >= limit { break }
            rawRows.append((pid, cpu, mem, displayName))
            if rawRows.count >= max(limit, 12) { break }
        }

        return attributeEstimatedPower(
            rows: rawRows,
            systemWatts: systemWatts,
            assertionPids: assertionPids,
            limit: limit
        )
    }

    public static func readAccessoryBatteries() -> [AccessoryBatteryInfo] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("AppleDeviceManagementHIDEventService"),
            &iter
        ) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iter) }

        var results: [AccessoryBatteryInfo] = []
        var seen = Set<String>()
        while case let svc = IOIteratorNext(iter), svc != 0 {
            defer { IOObjectRelease(svc) }
            var unmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(svc, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let props = unmanaged?.takeRetainedValue() as? [String: Any],
                  let pct = (props["BatteryPercent"] as? NSNumber)?.intValue else {
                continue
            }
            let name = (props["Product"] as? String) ?? "Bluetooth Accessory"
            let transport = (props["Transport"] as? String) ?? "Bluetooth"
            let vid = (props["VendorID"] as? NSNumber)?.intValue
            let id = "\(name)-\(transport)"
            guard !seen.contains(id) else { continue }
            seen.insert(id)
            results.append(AccessoryBatteryInfo(id: id, name: name, transport: transport, batteryPercent: pct, vendorID: vid))
        }
        return results
    }
}
