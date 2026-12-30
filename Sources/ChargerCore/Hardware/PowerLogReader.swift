import Darwin
import Foundation

/// Parses macOS `pmset -g log`, `pmset -g custom`, and `pmset -g batt`
/// for 24-hour battery usage history bars, sleep drain events, and power policy.
public enum PowerLogReader {
    public struct ParsedPowerLog: Sendable {
        public let buckets: [UsageHistoryBucket]
        public let sleepEvents: [SleepDrainEvent]
    }

    public static func readLivePowerLog(currentSoc: Int, isOnAC: Bool) -> ParsedPowerLog {
        let logOutput = runCommand("/usr/bin/pmset", args: ["-g", "log"])
        return parsePowerLog(logOutput, currentSoc: currentSoc, isOnAC: isOnAC, now: Date())
    }

    public static func readLivePowerPolicy() -> SystemPowerPolicy {
        let customOut = runCommand("/usr/bin/pmset", args: ["-g", "custom"])
        let battOut = runCommand("/usr/bin/pmset", args: ["-g", "batt"])
        return parsePowerPolicy(customOutput: customOut, battOutput: battOut)
    }

    // MARK: - Pure Parsers (Unit-Tested)

    public static func parsePowerLog(
        _ text: String,
        currentSoc: Int,
        isOnAC: Bool,
        now: Date = Date(),
        bucketCount: Int = 48
    ) -> ParsedPowerLog {
        struct RawPoint {
            let date: Date
            let soc: Int
            let onAC: Bool
        }

        struct RelevantLine {
            let date: Date
            let line: String
        }

        let cutoff = now.addingTimeInterval(-24 * 3600)
        // Stop scanning older lines once we pass 72h before now (bounds pathological multi-week logs).
        let hardStop = now.addingTimeInterval(-72 * 3600)

        let allLines = text.split(separator: "\n", omittingEmptySubsequences: true)
        var inWindowLines: [RelevantLine] = []
        var preCutoffAnchor: RawPoint?

        // Scan backwards from newest to oldest so we cover the full 24h window regardless of assertion volume
        // and capture the latest pre-cutoff charge reading as the true -24h starting state.
        for line in allLines.reversed() {
            guard line.count >= 25 else { continue }
            let hasChargeMarker = line.contains("Charge:")
            let isSleepOrWake = line.contains("Entering Sleep")
                || line.contains("DarkWake")
                || line.contains("Wake from")
                || line.contains("Wake  ")
            guard hasChargeMarker || isSleepOrWake else { continue }

            guard let date = parsePmsetTimestamp(line) else { continue }
            if date > now.addingTimeInterval(60) { continue }

            if date < cutoff {
                if preCutoffAnchor == nil, hasChargeMarker {
                    let s = String(line)
                    if let parsed = extractPowerState(from: s) {
                        preCutoffAnchor = RawPoint(date: date, soc: parsed.soc, onAC: parsed.onAC)
                        break
                    }
                }
                if date < hardStop {
                    break
                }
                continue
            }

            inWindowLines.append(RelevantLine(date: date, line: String(line)))
        }

        // Process in-window events in ascending chronological order.
        var points: [RawPoint] = []
        if let anchor = preCutoffAnchor {
            points.append(anchor)
        }
        var sleepEvents: [SleepDrainEvent] = []

        var pendingSleepDate: Date?
        var pendingSleepSoc: Int?
        var pendingDarkWakes = 0
        var pendingDarkWakeReasons: [String: Int] = [:]

        for item in inWindowLines.reversed() {
            let s = item.line
            let date = item.date

            if let parsed = extractPowerState(from: s) {
                points.append(RawPoint(date: date, soc: parsed.soc, onAC: parsed.onAC))
            }

            if s.contains("Entering Sleep") {
                // Keep the original sleep start across DarkWake -> Maintenance Sleep loops
                // so overnight sleep sessions aren't truncated to the final 3-5s maintenance sleep.
                if pendingSleepDate == nil {
                    pendingSleepDate = date
                    pendingSleepSoc = extractCharge(from: s) ?? points.last?.soc
                    pendingDarkWakes = 0
                    pendingDarkWakeReasons = [:]
                }
            } else if s.contains("DarkWake") {
                if pendingSleepDate != nil {
                    pendingDarkWakes += 1
                    let dwReason = extractWakeReason(from: s)
                    pendingDarkWakeReasons[dwReason, default: 0] += 1
                }
            } else if s.contains("Wake from") || s.contains("Wake  ") {
                if let sDate = pendingSleepDate, let sSoc = pendingSleepSoc {
                    let wSoc = extractCharge(from: s) ?? points.last?.soc ?? sSoc
                    let durMin = date.timeIntervalSince(sDate) / 60.0
                    if durMin >= 5 {
                        let reason = extractWakeReason(from: s)
                        sleepEvents.append(SleepDrainEvent(
                            sleepStart: sDate,
                            wakeEnd: date,
                            startSoc: sSoc,
                            endSoc: wSoc,
                            darkWakeCount: pendingDarkWakes,
                            wakeReason: reason,
                            darkWakeReasons: pendingDarkWakeReasons
                        ))
                    }
                }
                pendingSleepDate = nil
                pendingSleepSoc = nil
                pendingDarkWakes = 0
                pendingDarkWakeReasons = [:]
            }
        }

        let clampedCurrentSoc = min(100, max(0, currentSoc))
        points.append(RawPoint(date: now, soc: clampedCurrentSoc, onAC: isOnAC))
        points.sort { $0.date < $1.date }

        // Build uniform buckets across the last 24h (default 48 buckets = 30 min each).
        let count = max(1, bucketCount)
        let spanSec: Double = 24 * 3600
        let stepSec = spanSec / Double(count)
        var buckets: [UsageHistoryBucket] = []
        buckets.reserveCapacity(count)

        for idx in 0..<count {
            let bucketStart = cutoff.addingTimeInterval(Double(idx) * stepSec)
            let bucketEnd = cutoff.addingTimeInterval(Double(idx + 1) * stepSec)

            // 1. Prefer an actual logged event inside this bucket.
            if let inBucket = points.last(where: { $0.date > bucketStart && $0.date <= bucketEnd }) {
                buckets.append(UsageHistoryBucket(
                    id: idx,
                    timestamp: bucketEnd,
                    socPercent: inBucket.soc,
                    isOnAC: inBucket.onAC,
                    hasData: true
                ))
                continue
            }

            // 2. Otherwise carry forward from the last known event before bucketEnd
            //    (interpolating smoothly when bracketed by same-source samples within 6h).
            if let prev = points.last(where: { $0.date <= bucketEnd }) {
                var soc = prev.soc
                if let next = points.first(where: { $0.date > bucketEnd }),
                   prev.onAC == next.onAC {
                    let gap = next.date.timeIntervalSince(prev.date)
                    if gap > 0 && gap <= 6 * 3600 && abs(next.soc - prev.soc) >= 2 {
                        let frac = bucketEnd.timeIntervalSince(prev.date) / gap
                        let interp = Double(prev.soc) + Double(next.soc - prev.soc) * frac
                        soc = min(100, max(0, Int(interp.rounded())))
                    }
                }
                buckets.append(UsageHistoryBucket(
                    id: idx,
                    timestamp: bucketEnd,
                    socPercent: soc,
                    isOnAC: prev.onAC,
                    hasData: true
                ))
            } else {
                // 3. No log data exists before this time: mark explicitly as unlogged instead of fabricating 100%.
                buckets.append(UsageHistoryBucket(
                    id: idx,
                    timestamp: bucketEnd,
                    socPercent: 0,
                    isOnAC: false,
                    hasData: false
                ))
            }
        }

        return ParsedPowerLog(buckets: buckets, sleepEvents: Array(sleepEvents.suffix(12).reversed()))
    }

    public static func parsePowerPolicy(customOutput: String, battOutput: String) -> SystemPowerPolicy {
        var section = ""
        var lpmBatt = false, lpmAC = false
        var napBatt = false, napAC = false
        var hib = 3
        var dispBatt = 2, dispAC = 10
        var wompAC = false

        for rawLine in customOutput.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Battery Power:") { section = "batt"; continue }
            if line.hasPrefix("AC Power:") { section = "ac"; continue }

            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 2, let val = Int(parts[1]) else { continue }
            let key = String(parts[0])
            switch key {
            case "lowpowermode":
                if section == "batt" { lpmBatt = (val != 0) } else if section == "ac" { lpmAC = (val != 0) }
            case "powernap":
                if section == "batt" { napBatt = (val != 0) } else if section == "ac" { napAC = (val != 0) }
            case "hibernatemode":
                hib = val
            case "displaysleep":
                if section == "batt" { dispBatt = val } else if section == "ac" { dispAC = val }
            case "womp":
                if section == "ac" { wompAC = (val != 0) }
            default: break
            }
        }

        // Parse "3:04 remaining" from `pmset -g batt`
        var remaining: String? = nil
        if let match = battOutput.range(of: #"\d+:\d{2}\s+remaining"#, options: .regularExpression) {
            remaining = String(battOutput[match]).replacingOccurrences(of: " remaining", with: "")
        }

        return SystemPowerPolicy(
            lowPowerModeBattery: lpmBatt,
            lowPowerModeAC: lpmAC,
            powerNapBattery: napBatt,
            powerNapAC: napAC,
            hibernateMode: hib,
            displaySleepBatteryMin: dispBatt,
            displaySleepACMin: dispAC,
            wakeOnNetworkAC: wompAC,
            pmsetTimeRemainingText: remaining
        )
    }

    /// Fast zero-allocation parser for pmset timestamps: `yyyy-MM-dd HH:mm:ss ±HHMM`.
    private static func parsePmsetTimestamp(_ line: Substring) -> Date? {
        let utf8 = line.utf8
        guard utf8.count >= 25 else { return nil }
        let idx = utf8.startIndex
        func byte(_ offset: Int) -> UInt8 {
            utf8[utf8.index(idx, offsetBy: offset)]
        }
        guard byte(4) == 45, byte(7) == 45, byte(10) == 32,
              byte(13) == 58, byte(16) == 58, byte(19) == 32 else {
            return nil
        }
        let signByte = byte(20)
        guard signByte == 43 || signByte == 45 else { return nil }

        func digits(_ start: Int, _ len: Int) -> Int? {
            var val = 0
            for i in 0..<len {
                let b = byte(start + i)
                guard b >= 48 && b <= 57 else { return nil }
                val = val * 10 + Int(b - 48)
            }
            return val
        }

        guard let year = digits(0, 4),
              let month = digits(5, 2), (1...12).contains(month),
              let day = digits(8, 2), (1...31).contains(day),
              let hour = digits(11, 2), (0...23).contains(hour),
              let minute = digits(14, 2), (0...59).contains(minute),
              let second = digits(17, 2), (0...60).contains(second),
              let tzHour = digits(21, 2),
              let tzMin = digits(23, 2) else {
            return nil
        }

        var tmVal = tm()
        tmVal.tm_year = Int32(year - 1900)
        tmVal.tm_mon = Int32(month - 1)
        tmVal.tm_mday = Int32(day)
        tmVal.tm_hour = Int32(hour)
        tmVal.tm_min = Int32(minute)
        tmVal.tm_sec = Int32(second)
        let utcSeconds = timegm(&tmVal)
        let tzOffsetSec = (tzHour * 3600 + tzMin * 60) * (signByte == 45 ? -1 : 1)
        return Date(timeIntervalSince1970: TimeInterval(utcSeconds - tzOffsetSec))
    }

    private static func extractPowerState(from line: String) -> (soc: Int, onAC: Bool)? {
        let onAC: Bool
        if line.range(of: "Using AC", options: .caseInsensitive) != nil {
            onAC = true
        } else if line.range(of: "Using Batt", options: .caseInsensitive) != nil {
            onAC = false
        } else {
            return nil
        }
        guard let soc = extractCharge(from: line) else { return nil }
        return (min(100, max(0, soc)), onAC)
    }

    private static func extractCharge(from line: String) -> Int? {
        if let r = line.range(of: "Charge:") {
            let after = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
            let digits = after.prefix { $0.isNumber }
            return Int(digits)
        }
        return nil
    }

    private static func extractWakeReason(from line: String) -> String {
        if let r = line.range(of: "due to ") {
            let tail = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            return String(tail.prefix(48))
        }
        return "System Wake"
    }

    private static func runCommand(_ path: String, args: [String]) -> String {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}
