import Foundation

// MARK: - USB-PD Decoded Models

public enum PDOSupplyType: String, Sendable, Codable, Hashable {
    case fixed = "Fixed"
    case battery = "Battery"
    case variable = "Variable"
    case sprPPS = "SPR PPS"
    case eprAVS = "EPR AVS"
    case sprAVS = "SPR AVS"
    case unknownAPDO = "APDO"
}

public struct DecodedPDO: Sendable, Codable, Hashable, Identifiable {
    public var id: String { "\(position)-\(rawHex)" }
    public let position: Int
    public let raw: UInt32
    public let rawHex: String
    public let supplyType: PDOSupplyType
    public let minVoltageV: Double
    public let maxVoltageV: Double
    public let maxCurrentA: Double
    public let maxWatts: Double
    public let secondaryRangeDescription: String?
    public let dualRolePower: Bool
    public let unconstrainedPower: Bool
    public let dualRoleData: Bool
    public let usbCommunicationsCapable: Bool
    public let eprModeCapable: Bool

    public var isEPR: Bool {
        position > 7 || maxVoltageV > 20.5 || supplyType == .eprAVS
    }

    public var isProgrammable: Bool {
        supplyType == .sprPPS || supplyType == .sprAVS || supplyType == .eprAVS
    }

    public var voltageLabel: String {
        if abs(minVoltageV - maxVoltageV) < 0.01 {
            return String(format: "%.2f V", maxVoltageV)
        }
        return String(format: "%.2f–%.2f V", minVoltageV, maxVoltageV)
    }

    public var summary: String {
        if let sec = secondaryRangeDescription {
            return "\(supplyType.rawValue) \(sec)"
        }
        return String(format: "%@ %@ @ %.2f A (%.1f W)", supplyType.rawValue, voltageLabel, maxCurrentA, maxWatts)
    }
}

public struct DecodedRDO: Sendable, Codable, Hashable {
    public let raw: UInt32
    public let rawHex: String
    public let objectPosition: Int
    public let operatingCurrentA: Double?
    public let maxCurrentA: Double?
    public let operatingVoltageV: Double?
    public let operatingPowerW: Double?
    public let capabilityMismatch: Bool
    public let usbCommunicationsCapable: Bool
    public let noUSBSuspend: Bool
    public let unchunkedExtendedMessages: Bool
    public let eprModeCapable: Bool
}

// MARK: - USB-PD 3.0 / 3.1 (EPR) / 3.2 (SPR AVS) Decoder

public struct DecodedChargingReason: Sendable, Codable, Hashable, Identifiable {
    public var id: String { "\(category)-\(rawHex)" }
    public let category: String
    public let rawHex: String
    public let title: String
    public let detail: String
    public let severity: String // "info", "warning", "critical"

    public var summary: String {
        "\(title) (\(rawHex))"
    }

    public init(category: String, rawHex: String, title: String, detail: String, severity: String) {
        self.category = category
        self.rawHex = rawHex
        self.title = title
        self.detail = detail
        self.severity = severity
    }
}

public enum USBPDDecoder {
    public static func decodePDO(_ raw: UInt32, position: Int) -> DecodedPDO {
        let hex = String(format: "0x%08X", raw)
        let typeBits = (raw >> 30) & 0x3

        switch typeBits {
        case 0: // Fixed Supply
            let drp = ((raw >> 29) & 1) != 0
            let unconstrained = ((raw >> 27) & 1) != 0
            let usbComm = ((raw >> 26) & 1) != 0
            let drd = ((raw >> 25) & 1) != 0
            let eprCapable = ((raw >> 23) & 1) != 0
            let voltage = Double((raw >> 10) & 0x3FF) * 0.05
            let current = Double(raw & 0x3FF) * 0.01
            return DecodedPDO(
                position: position,
                raw: raw,
                rawHex: hex,
                supplyType: .fixed,
                minVoltageV: voltage,
                maxVoltageV: voltage,
                maxCurrentA: current,
                maxWatts: voltage * current,
                secondaryRangeDescription: nil,
                dualRolePower: drp,
                unconstrainedPower: unconstrained,
                dualRoleData: drd,
                usbCommunicationsCapable: usbComm,
                eprModeCapable: eprCapable
            )

        case 1: // Battery Supply
            let maxV = Double((raw >> 20) & 0x3FF) * 0.05
            let minV = Double((raw >> 10) & 0x3FF) * 0.05
            let maxW = Double(raw & 0x3FF) * 0.25
            let estCurrent = maxV > 0 ? maxW / maxV : 0
            return DecodedPDO(
                position: position,
                raw: raw,
                rawHex: hex,
                supplyType: .battery,
                minVoltageV: minV,
                maxVoltageV: maxV,
                maxCurrentA: estCurrent,
                maxWatts: maxW,
                secondaryRangeDescription: nil,
                dualRolePower: false,
                unconstrainedPower: false,
                dualRoleData: false,
                usbCommunicationsCapable: false,
                eprModeCapable: false
            )

        case 2: // Variable Supply (non-Battery)
            let maxV = Double((raw >> 20) & 0x3FF) * 0.05
            let minV = Double((raw >> 10) & 0x3FF) * 0.05
            let maxA = Double(raw & 0x3FF) * 0.01
            return DecodedPDO(
                position: position,
                raw: raw,
                rawHex: hex,
                supplyType: .variable,
                minVoltageV: minV,
                maxVoltageV: maxV,
                maxCurrentA: maxA,
                maxWatts: maxV * maxA,
                secondaryRangeDescription: nil,
                dualRolePower: false,
                unconstrainedPower: false,
                dualRoleData: false,
                usbCommunicationsCapable: false,
                eprModeCapable: false
            )

        default: // 3 = Augmented Power Data Object (APDO)
            let subType = (raw >> 28) & 0x3
            switch subType {
            case 0: // SPR PPS (USB-PD 3.0)
                let maxV = Double((raw >> 17) & 0xFF) * 0.1
                let minV = Double((raw >> 8) & 0xFF) * 0.1
                let maxA = Double(raw & 0x7F) * 0.05
                return DecodedPDO(
                    position: position,
                    raw: raw,
                    rawHex: hex,
                    supplyType: .sprPPS,
                    minVoltageV: minV,
                    maxVoltageV: maxV,
                    maxCurrentA: maxA,
                    maxWatts: maxV * maxA,
                    secondaryRangeDescription: nil,
                    dualRolePower: false,
                    unconstrainedPower: false,
                    dualRoleData: false,
                    usbCommunicationsCapable: false,
                    eprModeCapable: false
                )

            case 1: // EPR AVS (USB-PD 3.1)
                let maxV = Double((raw >> 17) & 0x1FF) * 0.1
                let minV = Double((raw >> 8) & 0xFF) * 0.1
                let pdpW = Double(raw & 0xFF)
                let estA = maxV > 0 ? pdpW / maxV : 0
                return DecodedPDO(
                    position: position,
                    raw: raw,
                    rawHex: hex,
                    supplyType: .eprAVS,
                    minVoltageV: minV,
                    maxVoltageV: maxV,
                    maxCurrentA: estA,
                    maxWatts: pdpW,
                    secondaryRangeDescription: nil,
                    dualRolePower: false,
                    unconstrainedPower: false,
                    dualRoleData: false,
                    usbCommunicationsCapable: false,
                    eprModeCapable: true
                )

            case 2: // SPR AVS (USB-PD 3.2)
                let maxCurrent9to15 = Double((raw >> 10) & 0x3FF) * 0.01
                let maxCurrent15to20 = Double(raw & 0x3FF) * 0.01
                let maxV = maxCurrent15to20 > 0 ? 20.0 : 15.0
                let maxA = max(maxCurrent9to15, maxCurrent15to20)
                let maxW = max(15.0 * maxCurrent9to15, 20.0 * maxCurrent15to20)
                let desc = String(
                    format: "9–15V @ %.2fA / 15–20V @ %.2fA",
                    maxCurrent9to15,
                    maxCurrent15to20
                )
                return DecodedPDO(
                    position: position,
                    raw: raw,
                    rawHex: hex,
                    supplyType: .sprAVS,
                    minVoltageV: 9.0,
                    maxVoltageV: maxV,
                    maxCurrentA: maxA,
                    maxWatts: maxW,
                    secondaryRangeDescription: desc,
                    dualRolePower: false,
                    unconstrainedPower: false,
                    dualRoleData: false,
                    usbCommunicationsCapable: false,
                    eprModeCapable: false
                )

            default:
                return DecodedPDO(
                    position: position,
                    raw: raw,
                    rawHex: hex,
                    supplyType: .unknownAPDO,
                    minVoltageV: 0,
                    maxVoltageV: 0,
                    maxCurrentA: 0,
                    maxWatts: 0,
                    secondaryRangeDescription: "Reserved APDO (sub=\(subType))",
                    dualRolePower: false,
                    unconstrainedPower: false,
                    dualRoleData: false,
                    usbCommunicationsCapable: false,
                    eprModeCapable: false
                )
            }
        }
    }

    public static func decodeRDO(_ raw: UInt32, pdos: [DecodedPDO] = []) -> DecodedRDO {
        let hex = String(format: "0x%08X", raw)
        let pos = Int((raw >> 28) & 0xF)
        let capMismatch = ((raw >> 26) & 1) != 0
        let usbComm = ((raw >> 25) & 1) != 0
        let noSuspend = ((raw >> 24) & 1) != 0
        let unchunked = ((raw >> 23) & 1) != 0
        let eprCapable = ((raw >> 22) & 1) != 0

        let matched = pdos.first { $0.position == pos }
        if matched?.supplyType == .sprPPS {
            let opV = Double((raw >> 9) & 0xFFF) * 0.02
            let opA = Double(raw & 0x7F) * 0.05
            return DecodedRDO(
                raw: raw,
                rawHex: hex,
                objectPosition: pos,
                operatingCurrentA: opA,
                maxCurrentA: opA,
                operatingVoltageV: opV,
                operatingPowerW: opV * opA,
                capabilityMismatch: capMismatch,
                usbCommunicationsCapable: usbComm,
                noUSBSuspend: noSuspend,
                unchunkedExtendedMessages: unchunked,
                eprModeCapable: eprCapable
            )
        }

        if matched?.supplyType == .eprAVS || matched?.supplyType == .sprAVS {
            // USB-PD 3.1/3.2 AVS RDO: Output Voltage bits 20..9 (25mV units), Operating Current bits 6..0 (50mA units)
            let opV = Double((raw >> 9) & 0xFFF) * 0.025
            let opA = Double(raw & 0x7F) * 0.05
            return DecodedRDO(
                raw: raw,
                rawHex: hex,
                objectPosition: pos,
                operatingCurrentA: opA,
                maxCurrentA: opA,
                operatingVoltageV: opV,
                operatingPowerW: opV * opA,
                capabilityMismatch: capMismatch,
                usbCommunicationsCapable: usbComm,
                noUSBSuspend: noSuspend,
                unchunkedExtendedMessages: unchunked,
                eprModeCapable: eprCapable
            )
        }

        if matched?.supplyType == .battery {
            // Battery RDO: Operating Power bits 19..10 (250mW units), Max Operating Power bits 9..0 (250mW units)
            let opW = Double((raw >> 10) & 0x3FF) * 0.25
            let opV = matched?.maxVoltageV
            let opA = (opV ?? 0) > 0 ? (opW / opV!) : nil
            return DecodedRDO(
                raw: raw,
                rawHex: hex,
                objectPosition: pos,
                operatingCurrentA: opA,
                maxCurrentA: opA,
                operatingVoltageV: opV,
                operatingPowerW: opW,
                capabilityMismatch: capMismatch,
                usbCommunicationsCapable: usbComm,
                noUSBSuspend: noSuspend,
                unchunkedExtendedMessages: unchunked,
                eprModeCapable: eprCapable
            )
        }

        let opA = Double((raw >> 10) & 0x3FF) * 0.01
        let maxA = Double(raw & 0x3FF) * 0.01
        let opV = matched?.maxVoltageV
        let opW = opV.map { $0 * opA }
        return DecodedRDO(
            raw: raw,
            rawHex: hex,
            objectPosition: pos,
            operatingCurrentA: opA,
            maxCurrentA: maxA,
            operatingVoltageV: opV,
            operatingPowerW: opW,
            capabilityMismatch: capMismatch,
            usbCommunicationsCapable: usbComm,
            noUSBSuspend: noSuspend,
            unchunkedExtendedMessages: unchunked,
            eprModeCapable: eprCapable
        )
    }

    // MARK: - Apple FamilyCode & Reason Bitmasks

    public static func decodeFamilyCode(_ code: UInt32) -> String {
        switch code {
        case 0x00000000: return "None / Disconnected"
        case 0xE000400A: return "USB-C PD"
        case 0xE000400B: return "USB-C PD (PPS/AVS)"
        case 0xE000400C: return "MagSafe 3 (USB-PD)"
        case 0xE0004004: return "USB-C"
        case 0xE0004001: return "USB Standard"
        case 0xE0004002: return "USB Brick"
        case 0xE0004003: return "FireWire"
        case 0xE0004008: return "MagSafe"
        case 0xE0004009: return "MagSafe 2"
        default:
            if (code & 0xFFFF0000) == 0xE0000000 {
                return String(format: "Apple Power Family (0x%08X)", code)
            }
            return String(format: "0x%08X", code)
        }
    }

    public static func decodeChargingReasonDetails(
        slowReason: UInt32,
        inhibitReason: UInt32,
        notChargingReason: UInt32,
        ilimBackoff: UInt32
    ) -> [DecodedChargingReason] {
        var reasons: [DecodedChargingReason] = []
        if slowReason != 0 {
            let hex = String(format: "0x%X", slowReason)
            reasons.append(DecodedChargingReason(
                category: "SlowCharge",
                rawHex: hex,
                title: "Slow charging active",
                detail: "macOS or the charger IC requested reduced charge rate (often due to low-wattage adapter, thermal margin, or CV taper).",
                severity: "warning"
            ))
        }
        if inhibitReason != 0 {
            let hex = String(format: "0x%X", inhibitReason)
            reasons.append(DecodedChargingReason(
                category: "Inhibit",
                rawHex: hex,
                title: "Charging inhibited by OS/SMC",
                detail: "Battery charging is paused by Optimized Battery Charging, an active charge limiter, or thermal protection while AC runs the Mac.",
                severity: "info"
            ))
        }
        if notChargingReason != 0 && notChargingReason != 0x80 && notChargingReason != 0x2080 {
            // 0x80 = no adapter attached, 0x2080 = initial plug-in / settle hold on Apple Silicon
            let hex = String(format: "0x%X", notChargingReason)
            reasons.append(DecodedChargingReason(
                category: "NotCharging",
                rawHex: hex,
                title: "Charging paused by battery manager",
                detail: "The BMS/charger controller reported a non-charging hold condition (battery full, charge limit, or adapter negotiation hold).",
                severity: "info"
            ))
        }
        if ilimBackoff != 0 {
            let hex = String(format: "0x%X", ilimBackoff)
            reasons.append(DecodedChargingReason(
                category: "IlimBackoff",
                rawHex: hex,
                title: "Hardware input-current (ILIM) backoff",
                detail: "The Mac's charger IC reduced input current because VBUS drooped or hit adapter current limits — check cable resistance or adapter capacity.",
                severity: "critical"
            ))
        }
        return reasons
    }

    public static func decodeChargingReasons(
        slowReason: UInt32,
        inhibitReason: UInt32,
        notChargingReason: UInt32,
        ilimBackoff: UInt32
    ) -> [String] {
        decodeChargingReasonDetails(
            slowReason: slowReason,
            inhibitReason: inhibitReason,
            notChargingReason: notChargingReason,
            ilimBackoff: ilimBackoff
        ).map(\.summary)
    }
}

// MARK: - USB Vendor Database & Battery Mfg Decoder

public enum USBVendorDatabase {
    private static let vendors: [UInt16: String] = [
        0x05AC: "Apple Inc.",
        0x291A: "Anker Innovations",
        0x2B01: "UGREEN",
        0x2E7E: "Baseus",
        0x2207: "Satechi / Rockchip",
        0x17EF: "Lenovo",
        0x413C: "Dell",
        0x03F0: "HP Inc.",
        0x04E8: "Samsung",
        0x18D1: "Google",
        0x050D: "Belkin",
        0x2109: "VIA Labs",
        0x0BDA: "Realtek",
        0x0451: "Texas Instruments",
        0x04B4: "Infineon / Cypress",
        0x2981: "CalDigit",
        0x091E: "Sharge / Garmin",
        0x2C7C: "ZMI / Cuktech",
        0x2717: "Xiaomi / ZMI",
        0x2230: "Plugable",
        0x1E91: "Other World Computing (OWC)",
        0x054C: "Sony",
        0x057E: "Nintendo",
        0x8087: "Intel",
        0x0424: "Microchip / SMSC",
        0x05E3: "Genesys Logic",
        0x17E9: "DisplayLink",
        0x1DA0: "Parade Technologies",
        0x2B24: "NXP Semiconductors",
        0x0483: "STMicroelectronics",
        0x0B05: "ASUS",
        0x1532: "Razer",
        0x1462: "MSI",
        0x32AC: "Framework Computer",
        0x0502: "Acer",
        0x046D: "Logitech",
        0x12D1: "Huawei",
        0x22D9: "OPPO / OnePlus",
        0x2A70: "OnePlus",
        0x1057: "Motorola",
        0x045E: "Microsoft",
        0x0471: "Philips",
        0x174C: "ASMedia",
        0x0951: "Kingston",
        0x0781: "SanDisk",
        0x090C: "Silicon Motion",
        0x28DE: "Valve (Steam Deck)",
        0x16D0: "MCS / Open Hardware",
        0x10C4: "Silicon Labs",
        0x0403: "FTDI",
        0x2E8A: "Raspberry Pi",
        0x239A: "Adafruit",
        0x0E8D: "MediaTek",
        0x05C6: "Qualcomm",
        0x1004: "LG Electronics",
        0x04DA: "Panasonic",
        0x04A9: "Canon",
        0x04B0: "Nikon",
        0x04CB: "Fujifilm"
    ]

    private static let controllerICVendors: Set<UInt16> = [
        0x2109, 0x0BDA, 0x0451, 0x04B4, 0x0424, 0x05E3,
        0x1DA0, 0x2B24, 0x0483, 0x174C, 0x10C4, 0x0403
    ]

    public static func vendorName(for vid: UInt16) -> String? {
        guard vid != 0 else { return nil }
        return vendors[vid]
    }

    public static func isPDControllerChipVendor(_ vid: UInt16) -> Bool {
        controllerICVendors.contains(vid)
    }
}

public enum BatteryMfgDecoder {
    public static func decodeCellVendor(from data: Data?) -> String? {
        guard let data, !data.isEmpty else { return nil }
        let ascii = String(bytes: data.filter { $0 >= 32 && $0 <= 126 }, encoding: .ascii) ?? ""
        let known = ["ATL", "SMP", "SWD", "DSY", "LGC", "SDI", "BYD", "COS", "NVT", "SUNWODA", "DESAY", "SIMPLO"]
        for token in known {
            if ascii.localizedCaseInsensitiveContains(token) {
                return vendorFullName(token)
            }
        }
        let trimmed = ascii.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(24))
    }

    private static func vendorFullName(_ code: String) -> String {
        switch code.uppercased() {
        case "ATL": return "ATL (Amperex Technology)"
        case "SMP", "SIMPLO": return "Simplo Technology (SMP)"
        case "SWD", "SUNWODA": return "Sunwoda (SWD)"
        case "DSY", "DESAY": return "Desay (DSY)"
        case "LGC": return "LG Chem (LGC)"
        case "SDI": return "Samsung SDI"
        case "BYD": return "BYD"
        default: return code
        }
    }

    public static func decodeManufactureDate(_ raw: Int?) -> String? {
        guard let raw, raw > 0 else { return nil }
        // SBS packed date format: (year - 1980) * 512 + month * 32 + day
        if raw > 1980 && raw < 65536 {
            let year = ((raw >> 9) & 0x7F) + 1980
            let month = (raw >> 5) & 0x0F
            let day = raw & 0x1F
            if (2015...2035).contains(year), (1...12).contains(month), (1...31).contains(day) {
                return String(format: "%04d-%02d-%02d", year, month, day)
            }
        }
        return "\(raw)"
    }
}
