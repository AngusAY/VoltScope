import Foundation
import IOKit

// MARK: - AppleSMC 80-Byte C-ABI Client

public struct SMCKeyInfo: Sendable, Codable, Hashable {
    public let key: String
    public let dataSize: UInt32
    public let dataType: String
    public let attributes: UInt8
    public let isWritableAttribute: Bool

    public init(key: String, dataSize: UInt32, dataType: String, attributes: UInt8) {
        self.key = key
        self.dataSize = dataSize
        self.dataType = dataType
        self.attributes = attributes
        self.isWritableAttribute = (attributes & 0x40) != 0
    }
}

public struct SMCKeyProbeResult: Sendable, Codable, Hashable, Identifiable {
    public var id: String { key }
    public let key: String
    public let purpose: String
    public let exists: Bool
    public let dataSize: UInt32
    public let dataType: String
    public let attributes: UInt8
    public let isWritableAttribute: Bool
    public let kernelReturn: Int32
    public let smcResult: UInt8
    public let currentHex: String?
    public let note: String

    public init(
        key: String,
        purpose: String,
        exists: Bool,
        dataSize: UInt32 = 0,
        dataType: String = "",
        attributes: UInt8 = 0,
        isWritableAttribute: Bool = false,
        kernelReturn: Int32 = 0,
        smcResult: UInt8 = 0,
        currentHex: String? = nil,
        note: String = ""
    ) {
        self.key = key
        self.purpose = purpose
        self.exists = exists
        self.dataSize = dataSize
        self.dataType = dataType
        self.attributes = attributes
        self.isWritableAttribute = isWritableAttribute
        self.kernelReturn = kernelReturn
        self.smcResult = smcResult
        self.currentHex = currentHex
        self.note = note
    }
}

public struct SMCChargeControlCapabilities: Sendable, Codable, Hashable {
    public let runningAsRoot: Bool
    public let probedAt: Date
    public let keys: [SMCKeyProbeResult]
    public let supportsChargeInhibit: Bool
    public let chargeInhibitKey: String?
    public let supportsForceDischarge: Bool
    public let supportsMagSafeLED: Bool
    public let summary: String

    public init(
        runningAsRoot: Bool,
        probedAt: Date = Date(),
        keys: [SMCKeyProbeResult],
        supportsChargeInhibit: Bool,
        chargeInhibitKey: String?,
        supportsForceDischarge: Bool,
        supportsMagSafeLED: Bool,
        summary: String
    ) {
        self.runningAsRoot = runningAsRoot
        self.probedAt = probedAt
        self.keys = keys
        self.supportsChargeInhibit = supportsChargeInhibit
        self.chargeInhibitKey = chargeInhibitKey
        self.supportsForceDischarge = supportsForceDischarge
        self.supportsMagSafeLED = supportsMagSafeLED
        self.summary = summary
    }
}

public enum SMCError: Error, LocalizedError, Sendable {
    case serviceNotFound
    case openFailed(kern_return_t)
    case callFailed(key: String, kr: kern_return_t, smcResult: UInt8)
    case keyNotFound(String)
    case notPrivileged(String)
    case sizeMismatch(key: String, expected: UInt32, actual: Int)
    case unsupportedControl(String)

    public var errorDescription: String? {
        switch self {
        case .serviceNotFound:
            return "AppleSMC IOKit service not found."
        case .openFailed(let kr):
            return "Failed to open AppleSMC connection (kr=\(kr))."
        case .callFailed(let key, let kr, let res):
            return "SMC call failed for \(key) (kr=\(kr), smcResult=\(res))."
        case .keyNotFound(let key):
            return "SMC key \(key) does not exist on this Mac/macOS build."
        case .notPrivileged(let key):
            return "SMC key \(key) requires root privileges (kIOReturnNotPrivileged)."
        case .sizeMismatch(let key, let expected, let actual):
            return "SMC key \(key) expects \(expected) byte(s), got \(actual)."
        case .unsupportedControl(let msg):
            return msg
        }
    }
}

/// Low-level AppleSMC client using the exact 80-byte C-ABI struct buffer.
/// Swift's default struct alignment produces 76 bytes and fails with kIOReturnBadArgument (-536870206).
public final class AppleSMCClient: @unchecked Sendable {
    public static let bufferSize = 80
    private static let kSMCUserClientSelector: UInt32 = 2
    private static let kSMCReadKey: UInt8 = 5
    private static let kSMCWriteKey: UInt8 = 6
    private static let kSMCGetKeyFromIndex: UInt8 = 8
    private static let kSMCGetKeyInfo: UInt8 = 9
    private static let kSMCKeyNotFound: UInt8 = 132

    public static let shared = AppleSMCClient()

    private var connection: io_connect_t = 0
    private let lock = NSLock()

    public init() {}

    deinit {
        close()
    }

    public func open() throws {
        lock.lock()
        defer { lock.unlock() }
        if connection != 0 { return }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { throw SMCError.serviceNotFound }
        defer { IOObjectRelease(service) }
        var conn: io_connect_t = 0
        let kr = IOServiceOpen(service, mach_task_self_, 0, &conn)
        guard kr == KERN_SUCCESS else { throw SMCError.openFailed(kr) }
        connection = conn
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
    }

    // MARK: - FourCC & Buffer Helpers

    public static func fourCC(_ s: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in s.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }

    public static func fourCCString(_ value: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "????"
    }

    private static func writeUInt32LE(_ value: UInt32, into buf: inout [UInt8], offset: Int) {
        buf[offset] = UInt8(value & 0xFF)
        buf[offset + 1] = UInt8((value >> 8) & 0xFF)
        buf[offset + 2] = UInt8((value >> 16) & 0xFF)
        buf[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    private static func readUInt32LE(from buf: [UInt8], offset: Int) -> UInt32 {
        UInt32(buf[offset])
            | (UInt32(buf[offset + 1]) << 8)
            | (UInt32(buf[offset + 2]) << 16)
            | (UInt32(buf[offset + 3]) << 24)
    }

    private func callSMC(input: [UInt8]) -> (kr: kern_return_t, output: [UInt8]) {
        var out = [UInt8](repeating: 0, count: Self.bufferSize)
        var outSize = Self.bufferSize
        let kr: kern_return_t = input.withUnsafeBytes { inPtr in
            out.withUnsafeMutableBytes { outPtr in
                IOConnectCallStructMethod(
                    connection,
                    Self.kSMCUserClientSelector,
                    inPtr.baseAddress,
                    Self.bufferSize,
                    outPtr.baseAddress,
                    &outSize
                )
            }
        }
        return (kr, out)
    }

    // MARK: - Key Info / Read / Write

    public func getKeyInfo(_ key: String) throws -> SMCKeyInfo {
        try open()
        lock.lock()
        defer { lock.unlock() }

        var input = [UInt8](repeating: 0, count: Self.bufferSize)
        Self.writeUInt32LE(Self.fourCC(key), into: &input, offset: 0)
        input[42] = Self.kSMCGetKeyInfo

        let (kr, out) = callSMC(input: input)
        if kr == kIOReturnNotPrivileged {
            throw SMCError.notPrivileged(key)
        }
        guard kr == KERN_SUCCESS else {
            throw SMCError.callFailed(key: key, kr: kr, smcResult: out[40])
        }
        let smcRes = out[40]
        if smcRes == Self.kSMCKeyNotFound {
            throw SMCError.keyNotFound(key)
        }
        guard smcRes == 0 else {
            throw SMCError.callFailed(key: key, kr: kr, smcResult: smcRes)
        }
        let dataSize = Self.readUInt32LE(from: out, offset: 28)
        let dataType = Self.fourCCString(Self.readUInt32LE(from: out, offset: 32))
        let attributes = out[36]
        return SMCKeyInfo(key: key, dataSize: dataSize, dataType: dataType, attributes: attributes)
    }

    public func readKeyRaw(_ key: String) throws -> (info: SMCKeyInfo, bytes: [UInt8]) {
        let info = try getKeyInfo(key)
        lock.lock()
        defer { lock.unlock() }

        var input = [UInt8](repeating: 0, count: Self.bufferSize)
        Self.writeUInt32LE(Self.fourCC(key), into: &input, offset: 0)
        Self.writeUInt32LE(info.dataSize, into: &input, offset: 28)
        input[42] = Self.kSMCReadKey

        let (kr, out) = callSMC(input: input)
        if kr == kIOReturnNotPrivileged {
            throw SMCError.notPrivileged(key)
        }
        guard kr == KERN_SUCCESS else {
            throw SMCError.callFailed(key: key, kr: kr, smcResult: out[40])
        }
        let smcRes = out[40]
        guard smcRes == 0 else {
            throw SMCError.callFailed(key: key, kr: kr, smcResult: smcRes)
        }
        let count = min(Int(info.dataSize), 32)
        let payload = Array(out[48..<(48 + count)])
        return (info, payload)
    }

    public func writeKeyRaw(_ key: String, bytes: [UInt8]) throws {
        let info = try getKeyInfo(key)
        guard bytes.count == Int(info.dataSize) else {
            throw SMCError.sizeMismatch(key: key, expected: info.dataSize, actual: bytes.count)
        }
        lock.lock()
        defer { lock.unlock() }

        var input = [UInt8](repeating: 0, count: Self.bufferSize)
        Self.writeUInt32LE(Self.fourCC(key), into: &input, offset: 0)
        Self.writeUInt32LE(info.dataSize, into: &input, offset: 28)
        input[42] = Self.kSMCWriteKey
        for (i, b) in bytes.prefix(32).enumerated() {
            input[48 + i] = b
        }

        let (kr, out) = callSMC(input: input)
        if kr == kIOReturnNotPrivileged {
            throw SMCError.notPrivileged(key)
        }
        guard kr == KERN_SUCCESS && out[40] == 0 else {
            throw SMCError.callFailed(key: key, kr: kr, smcResult: out[40])
        }
    }

    // MARK: - Typed Decoders

    public static func decodeFloat(_ bytes: [UInt8], dataType: String) -> Double? {
        if dataType == "flt " && bytes.count >= 4 {
            let bits = UInt32(bytes[0])
                | (UInt32(bytes[1]) << 8)
                | (UInt32(bytes[2]) << 16)
                | (UInt32(bytes[3]) << 24)
            return Double(Float(bitPattern: bits))
        }
        if dataType == "sp78" && bytes.count >= 2 {
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0
        }
        if dataType == "fpe2" && bytes.count >= 2 {
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 4.0
        }
        if dataType == "ui16" && bytes.count >= 2 {
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw)
        }
        if dataType == "ui8 " && bytes.count >= 1 {
            return Double(bytes[0])
        }
        return nil
    }

    private func readDouble(_ key: String) -> Double? {
        guard let (info, bytes) = try? readKeyRaw(key) else { return nil }
        return Self.decodeFloat(bytes, dataType: info.dataType)
    }

    private func readBankVolts(_ key: String) -> Double? {
        guard let (info, bytes) = try? readKeyRaw(key) else { return nil }
        if info.dataType == "ui16" && bytes.count >= 2 {
            // Apple Silicon BC1V/BC2V/BC3V are millivolts (big-endian or little-endian depending on SMC)
            let be = Int((UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            let le = Int(UInt16(bytes[0]) | (UInt16(bytes[1]) << 8))
            if (2500...5000).contains(be) { return Double(be) / 1000.0 }
            if (2500...5000).contains(le) { return Double(le) / 1000.0 }
            return Double(be) / 1000.0
        }
        if let v = Self.decodeFloat(bytes, dataType: info.dataType) {
            return v > 100.0 ? v / 1000.0 : v
        }
        return nil
    }

    // MARK: - High-Level Read-Only Sensor Batch

    public func readSensors() -> SMCSensorSnapshot {
        do {
            try open()
        } catch {
            return .unavailable
        }

        let tb0 = readDouble("TB0T")
        let tb1 = readDouble("TB1T")
        let tb2 = readDouble("TB2T")
        let pdtr = readDouble("PDTR")
        let pstr = readDouble("PSTR")
        let vd0r = readDouble("VD0R")
        let id0r = readDouble("ID0R")
        let bc1v = readBankVolts("BC1V")
        let bc2v = readBankVolts("BC2V")
        let bc3v = readBankVolts("BC3V")

        let chieRaw: UInt8? = (try? readKeyRaw("CHIE").bytes.first) ?? nil
        let aclcRaw: UInt8? = (try? readKeyRaw("ACLC").bytes.first) ?? nil
        let ch0rRaw: UInt32? = {
            guard let (_, b) = try? readKeyRaw("CH0R"), b.count >= 4 else { return nil }
            return (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
        }()

        let anyValid = tb0 != nil || tb1 != nil || pstr != nil || pdtr != nil || chieRaw != nil
        return SMCSensorSnapshot(
            available: anyValid,
            batteryTemp0C: tb0,
            batteryTemp1C: tb1,
            batteryTemp2C: tb2,
            dcInWatts: pdtr,
            systemTotalWatts: pstr,
            dcInVolts: vd0r,
            dcInAmps: id0r,
            bank1Volts: bc1v,
            bank2Volts: bc2v,
            bank3Volts: bc3v,
            chieRaw: chieRaw,
            aclcRaw: aclcRaw,
            ch0rRaw: ch0rRaw
        )
    }

    // MARK: - Dynamic Charge-Control Capability Probe

    public func probeChargeControlCapabilities() -> SMCChargeControlCapabilities {
        let isRoot = (geteuid() == 0)
        let targets: [(String, String)] = [
            ("CHTE", "Apple Silicon Tahoe/Sequoia 4B charge inhibit"),
            ("CH0B", "Apple Silicon legacy 1B charge inhibit"),
            ("CH0C", "Apple Silicon legacy 1B charge inhibit mirror"),
            ("CH0I", "Apple Silicon adapter inhibit (legacy)"),
            ("CH0J", "macOS 27+ privileged charge control"),
            ("CHLS", "macOS 27+ privileged charge limit state"),
            ("CHIE", "External adapter pass-through inhibit (force discharge)"),
            ("ACLC", "MagSafe 3 LED control"),
            ("BCLM", "Intel Mac hardware battery charge limit max")
        ]

        var results: [SMCKeyProbeResult] = []
        for (key, purpose) in targets {
            do {
                let (info, bytes) = try readKeyRaw(key)
                let hex = "0x" + bytes.map { String(format: "%02X", $0) }.joined()
                results.append(SMCKeyProbeResult(
                    key: key,
                    purpose: purpose,
                    exists: true,
                    dataSize: info.dataSize,
                    dataType: info.dataType,
                    attributes: info.attributes,
                    isWritableAttribute: info.isWritableAttribute,
                    kernelReturn: 0,
                    smcResult: 0,
                    currentHex: hex,
                    note: info.isWritableAttribute ? "Present & RW" : "Present (Read-Only)"
                ))
            } catch SMCError.notPrivileged {
                results.append(SMCKeyProbeResult(
                    key: key,
                    purpose: purpose,
                    exists: true,
                    kernelReturn: kIOReturnNotPrivileged,
                    note: isRoot ? "Restricted even under root" : "Privileged-gated (probe under root)"
                ))
            } catch SMCError.keyNotFound {
                results.append(SMCKeyProbeResult(
                    key: key,
                    purpose: purpose,
                    exists: false,
                    smcResult: Self.kSMCKeyNotFound,
                    note: "Absent on this Mac/macOS"
                ))
            } catch SMCError.callFailed(_, let kr, let res) {
                results.append(SMCKeyProbeResult(
                    key: key,
                    purpose: purpose,
                    exists: false,
                    kernelReturn: kr,
                    smcResult: res,
                    note: "SMC error kr=\(kr) res=\(res)"
                ))
            } catch {
                results.append(SMCKeyProbeResult(
                    key: key,
                    purpose: purpose,
                    exists: false,
                    note: error.localizedDescription
                ))
            }
        }

        let writableInhibitKey = ["CHTE", "CH0B", "CH0C", "BCLM", "CH0J", "CHLS"].first { k in
            results.first(where: { $0.key == k && $0.exists && $0.isWritableAttribute }) != nil
        }
        let supportsDischarge = results.contains { $0.key == "CHIE" && $0.exists && $0.isWritableAttribute }
        let supportsLED = results.contains { $0.key == "ACLC" && $0.exists && $0.isWritableAttribute }

        var notes: [String] = []
        if let k = writableInhibitKey {
            notes.append("Charge inhibit supported via \(k).")
        } else if results.contains(where: { ($0.key == "CH0J" || $0.key == "CHLS") && $0.kernelReturn == kIOReturnNotPrivileged }) {
            notes.append(isRoot
                ? "CH0J/CHLS remain restricted by macOS kernel even under root; software reminders & CHIE discharge available."
                : "CH0J/CHLS are privileged-gated; run privileged probe to verify root writability.")
        } else {
            notes.append("No writable charge-inhibit SMC key found on this Mac/macOS build.")
        }
        if supportsDischarge { notes.append("Force Discharge (CHIE) available.") }
        if supportsLED { notes.append("MagSafe 3 LED (ACLC) available.") }

        return SMCChargeControlCapabilities(
            runningAsRoot: isRoot,
            keys: results,
            supportsChargeInhibit: writableInhibitKey != nil,
            chargeInhibitKey: writableInhibitKey,
            supportsForceDischarge: supportsDischarge,
            supportsMagSafeLED: supportsLED,
            summary: notes.joined(separator: " ")
        )
    }

    // MARK: - Safe Hardware Control Actions (Privileged Helper Only)

    public func setForceDischarge(_ enabled: Bool) throws {
        try writeKeyRaw("CHIE", bytes: [enabled ? 0x08 : 0x00])
    }

    public enum MagSafeLEDMode: String, Sendable, Codable, CaseIterable {
        case auto
        case green
        case amber
        case off

        public var smcByte: UInt8 {
            switch self {
            case .off: return 0x00
            case .auto: return 0x01
            case .green: return 0x03
            case .amber: return 0x04
            }
        }
    }

    public func setMagSafeLED(_ mode: MagSafeLEDMode) throws {
        try writeKeyRaw("ACLC", bytes: [mode.smcByte])
    }

    public func setChargeInhibit(_ inhibit: Bool, bclmTargetPct: Int = 80) throws -> String {
        // Dynamically pick the first writable inhibit key present on this Mac.
        if let info = try? getKeyInfo("CHTE"), info.isWritableAttribute {
            let payload: [UInt8] = info.dataSize == 4
                ? (inhibit ? [0x01, 0x00, 0x00, 0x00] : [0x00, 0x00, 0x00, 0x00])
                : [inhibit ? 0x01 : 0x00]
            try writeKeyRaw("CHTE", bytes: payload)
            return "CHTE"
        }
        if let info = try? getKeyInfo("CH0B"), info.isWritableAttribute {
            let val: UInt8 = inhibit ? 0x02 : 0x00
            try writeKeyRaw("CH0B", bytes: [val])
            if let cInfo = try? getKeyInfo("CH0C"), cInfo.isWritableAttribute {
                try? writeKeyRaw("CH0C", bytes: [val])
            }
            return "CH0B"
        }
        if let info = try? getKeyInfo("BCLM"), info.isWritableAttribute {
            let clamped = UInt8(min(100, max(40, bclmTargetPct)))
            try writeKeyRaw("BCLM", bytes: [inhibit ? clamped : 100])
            return "BCLM"
        }
        throw SMCError.unsupportedControl(
            "No writable charge-inhibit SMC key (CHTE/CH0B/BCLM) is exposed on this Mac/macOS build. Use CHIE force discharge or read-only reminders."
        )
    }

    /// Emergency Reset SMC Charging: restores every known override key that exists and is writable.
    public func resetAllChargeOverrides() -> [String] {
        var resetKeys: [String] = []
        if let info = try? getKeyInfo("CHIE"), info.isWritableAttribute {
            if (try? writeKeyRaw("CHIE", bytes: [0x00])) != nil { resetKeys.append("CHIE=0x00") }
        }
        if let info = try? getKeyInfo("CHTE"), info.isWritableAttribute {
            let zeros = [UInt8](repeating: 0, count: Int(info.dataSize))
            if (try? writeKeyRaw("CHTE", bytes: zeros)) != nil { resetKeys.append("CHTE=0") }
        }
        if let info = try? getKeyInfo("CH0B"), info.isWritableAttribute {
            if (try? writeKeyRaw("CH0B", bytes: [0x00])) != nil { resetKeys.append("CH0B=0x00") }
        }
        if let info = try? getKeyInfo("CH0C"), info.isWritableAttribute {
            if (try? writeKeyRaw("CH0C", bytes: [0x00])) != nil { resetKeys.append("CH0C=0x00") }
        }
        if let info = try? getKeyInfo("CH0I"), info.isWritableAttribute {
            if (try? writeKeyRaw("CH0I", bytes: [0x00])) != nil { resetKeys.append("CH0I=0x00") }
        }
        if let info = try? getKeyInfo("BCLM"), info.isWritableAttribute {
            if (try? writeKeyRaw("BCLM", bytes: [100])) != nil { resetKeys.append("BCLM=100") }
        }
        if let info = try? getKeyInfo("ACLC"), info.isWritableAttribute {
            if (try? writeKeyRaw("ACLC", bytes: [0x01])) != nil { resetKeys.append("ACLC=0x01") }
        }
        return resetKeys
    }

    // MARK: - Cooling Fans & Subsystem Power Rails (Read-Only)

    public func readFans() -> [SMCFanReading] {
        guard (try? open()) != nil else { return [] }
        let fanCount: Int = {
            guard let (info, bytes) = try? readKeyRaw("FNum"),
                  let val = Self.decodeFloat(bytes, dataType: info.dataType) else { return 2 }
            return min(4, max(0, Int(val)))
        }()

        var fans: [SMCFanReading] = []
        for idx in 0..<fanCount {
            let acKey = "F\(idx)Ac"
            let mnKey = "F\(idx)Mn"
            let mxKey = "F\(idx)Mx"
            let tgKey = "F\(idx)Tg"

            guard let (acInfo, acBytes) = try? readKeyRaw(acKey),
                  let current = Self.decodeFloat(acBytes, dataType: acInfo.dataType) else {
                continue
            }
            let minRPM = (try? readKeyRaw(mnKey)).flatMap { Self.decodeFloat($0.bytes, dataType: $0.info.dataType) } ?? 0
            let maxRPM = (try? readKeyRaw(mxKey)).flatMap { Self.decodeFloat($0.bytes, dataType: $0.info.dataType) } ?? 6000
            let targetRPM = (try? readKeyRaw(tgKey)).flatMap { Self.decodeFloat($0.bytes, dataType: $0.info.dataType) }

            let label = fanCount == 2 ? (idx == 0 ? "Left Fan" : "Right Fan") : "Fan \(idx + 1)"
            fans.append(SMCFanReading(
                index: idx,
                name: label,
                currentRPM: max(0, current),
                minRPM: max(0, minRPM),
                maxRPM: max(1, maxRPM),
                targetRPM: targetRPM
            ))
        }
        return fans
    }

    public func readBatteryRailWatts() -> Double? {
        guard (try? open()) != nil else { return nil }
        for key in ["PPBR", "PDBC", "PMVR"] {
            if let (info, bytes) = try? readKeyRaw(key),
               let val = Self.decodeFloat(bytes, dataType: info.dataType),
               val.isFinite {
                return val
            }
        }
        return nil
    }
}
