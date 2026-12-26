import Foundation
import Testing
@testable import ChargerCore

@Suite("USB-PD Decoder & Battery Mfg Tests")
struct USBPDDecoderTests {
    @Test("Verified live fixed 5V 3A Unconstrained PDO (0x0801912C)")
    func decodeFixed5VUnconstrained() {
        let pdo = USBPDDecoder.decodePDO(0x0801912C, position: 1)
        #expect(pdo.supplyType == .fixed)
        #expect(abs(pdo.maxVoltageV - 5.0) < 0.01)
        #expect(abs(pdo.maxCurrentA - 3.0) < 0.01)
        #expect(abs(pdo.maxWatts - 15.0) < 0.1)
        #expect(pdo.unconstrainedPower == true)
        #expect(pdo.dualRolePower == false)
    }

    @Test("Verified live fixed 5V 3A DRP+Unconstrained+DRD PDO (0x2A01912C)")
    func decodeFixed5VDRP() {
        let pdo = USBPDDecoder.decodePDO(0x2A01912C, position: 1)
        #expect(pdo.supplyType == .fixed)
        #expect(abs(pdo.maxVoltageV - 5.0) < 0.01)
        #expect(abs(pdo.maxCurrentA - 3.0) < 0.01)
        #expect(pdo.dualRolePower == true)
        #expect(pdo.unconstrainedPower == true)
        #expect(pdo.dualRoleData == true)
    }

    @Test("Verified live MagSafe 3 96W fixed PDO (0x000641D5)")
    func decodeMagSafe96W() {
        let pdo = USBPDDecoder.decodePDO(0x000641D5, position: 4)
        #expect(pdo.supplyType == .fixed)
        #expect(abs(pdo.maxVoltageV - 20.0) < 0.01)
        #expect(abs(pdo.maxCurrentA - 4.69) < 0.01)
        #expect(abs(pdo.maxWatts - 93.8) < 0.2)
    }

    @Test("Verified live SPR PPS APDO (0xC0DC213C)")
    func decodeSPRPPS() {
        let pdo = USBPDDecoder.decodePDO(0xC0DC213C, position: 5)
        #expect(pdo.supplyType == .sprPPS)
        #expect(abs(pdo.minVoltageV - 3.30) < 0.05)
        #expect(abs(pdo.maxVoltageV - 11.00) < 0.05)
        #expect(abs(pdo.maxCurrentA - 3.00) < 0.05)
        #expect(pdo.isProgrammable == true)
    }

    @Test("Verified live USB-PD 3.2 SPR AVS APDO (0xE004B177)")
    func decodeSPRAVS() {
        let pdo = USBPDDecoder.decodePDO(0xE004B177, position: 5)
        #expect(pdo.supplyType == .sprAVS)
        #expect(pdo.isProgrammable == true)
        #expect(pdo.secondaryRangeDescription?.contains("3.00A") == true)
        #expect(pdo.secondaryRangeDescription?.contains("3.75A") == true)
    }

    @Test("Verified live RDO (0x410755D5 and 0x4784B1D6)")
    func decodeVerifiedRDOs() {
        let pdo4 = USBPDDecoder.decodePDO(0x000641D5, position: 4)
        let rdo1 = USBPDDecoder.decodeRDO(0x410755D5, pdos: [pdo4])
        #expect(rdo1.objectPosition == 4)
        #expect(abs((rdo1.operatingCurrentA ?? 0) - 4.69) < 0.01)
        #expect(abs((rdo1.maxCurrentA ?? 0) - 4.69) < 0.01)
        #expect(rdo1.noUSBSuspend == true)
        #expect(abs((rdo1.operatingPowerW ?? 0) - 93.8) < 0.2)

        let rdo2 = USBPDDecoder.decodeRDO(0x4784B1D6, pdos: [pdo4])
        #expect(rdo2.objectPosition == 4)
    }

    @Test("Synthetic EPR AVS, Battery, Variable PDOs and MfgData vendor decoding")
    func decodeSyntheticAndMfg() {
        // EPR AVS: bits 31..28 = 0b1101 (0xD), maxV=28.0V (280 << 17), minV=15.0V (150 << 8), pdp=140W
        let eprRaw: UInt32 = (0b1101 << 28) | (280 << 17) | (150 << 8) | 140
        let epr = USBPDDecoder.decodePDO(eprRaw, position: 8)
        #expect(epr.supplyType == .eprAVS)
        #expect(epr.isEPR == true)
        #expect(abs(epr.maxVoltageV - 28.0) < 0.1)
        #expect(abs(epr.maxWatts - 140.0) < 0.5)

        let mfg = Data([0x00, 0x01, 0x41, 0x54, 0x4C, 0x20, 0x31]) // contains "ATL"
        let vendor = BatteryMfgDecoder.decodeCellVendor(from: mfg)
        #expect(vendor?.contains("ATL") == true)
    }

    @Test("USB-PD 3.1 EPR AVS, 3.2 SPR AVS, and Battery RDO decoding")
    func decodeAVSAndBatteryRDOs() {
        // EPR AVS PDO at pos 8 (15-28V, 140W)
        let eprRaw: UInt32 = (0b1101 << 28) | (280 << 17) | (150 << 8) | 140
        let eprPdo = USBPDDecoder.decodePDO(eprRaw, position: 8)
        // AVS RDO: pos 8 (8 << 28), 28.0V (1120 * 25mV << 9), 5.0A (100 * 50mA)
        let avsRdoRaw: UInt32 = (8 << 28) | (1120 << 9) | 100
        let avsRdo = USBPDDecoder.decodeRDO(avsRdoRaw, pdos: [eprPdo])
        #expect(avsRdo.objectPosition == 8)
        #expect(abs((avsRdo.operatingVoltageV ?? 0) - 28.0) < 0.05)
        #expect(abs((avsRdo.operatingCurrentA ?? 0) - 5.0) < 0.05)
        #expect(abs((avsRdo.operatingPowerW ?? 0) - 140.0) < 0.5)

        // Battery PDO at pos 2 (max 20V, min 10V, 60W = 240 * 250mW)
        let batPdoRaw: UInt32 = (1 << 30) | (400 << 20) | (200 << 10) | 240
        let batPdo = USBPDDecoder.decodePDO(batPdoRaw, position: 2)
        // Battery RDO: pos 2, operating power 45W (180 * 250mW << 10), max 60W (240)
        let batRdoRaw: UInt32 = (2 << 28) | (180 << 10) | 240
        let batRdo = USBPDDecoder.decodeRDO(batRdoRaw, pdos: [batPdo])
        #expect(batRdo.objectPosition == 2)
        #expect(abs((batRdo.operatingPowerW ?? 0) - 45.0) < 0.1)
    }

    @Test("Human-readable charging reason details ignore benign 0x80/0x2080 and classify ILIM/slow flags")
    func decodeChargingReasonDetails() {
        let benign = USBPDDecoder.decodeChargingReasonDetails(
            slowReason: 0, inhibitReason: 0, notChargingReason: 0x2080, ilimBackoff: 0
        )
        #expect(benign.isEmpty)

        let details = USBPDDecoder.decodeChargingReasonDetails(
            slowReason: 0x4, inhibitReason: 0x8, notChargingReason: 0x10, ilimBackoff: 0x2
        )
        #expect(details.count == 4)
        #expect(details.contains { $0.category == "IlimBackoff" && $0.severity == "critical" && $0.summary.contains("0x2") })
        #expect(details.contains { $0.category == "SlowCharge" && $0.severity == "warning" })
        #expect(details.contains { $0.category == "Inhibit" && $0.severity == "info" })
    }
}
