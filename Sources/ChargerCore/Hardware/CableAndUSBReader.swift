import Foundation
import IOKit

/// IOKit reader for USB-C ports, SOP / SOP' eMarker VDO decoding,
/// connected USB / Thunderbolt devices, negotiated speeds, and DisplayPort Alt-Mode.
public enum CableAndUSBReader {
    // MARK: - Pin & Orientation Decoders (Verified Integer Representation on macOS)

    public static func decodePlugOrientation(_ raw: Any?) -> String? {
        if let s = raw as? String, !s.isEmpty { return s }
        if let n = raw as? NSNumber {
            switch n.intValue {
            case 0: return "Unplugged"
            case 1: return "CC1 (Normal)"
            case 2: return "CC2 (Flipped)"
            default: return "Orient #\(n.intValue)"
            }
        }
        return nil
    }

    public static func decodePinRole(_ raw: Any?) -> String {
        if let s = raw as? String, !s.isEmpty { return s }
        if let n = raw as? NSNumber {
            switch n.intValue {
            case 0: return "Idle"
            case 1: return "USB3 TX"
            case 2: return "USB3 RX"
            case 3: return "Alt/DP TX"
            case 4: return "Alt/DP RX"
            case 5: return "USB4/TB"
            case 6: return "SBU/AUX"
            default: return "Mode \(n.intValue)"
            }
        }
        return "Idle"
    }

    // MARK: - USB-PD 3.0 / 3.1 SOP' Cable eMarker VDO Decoder (Pure, Unit-Tested)

    public static func decodeCableEMarkerVDOs(
        portName: String,
        sopRevision: Int?,
        idHeaderVDO: UInt32?,
        certStatVDO: UInt32?,
        productVDO: UInt32?,
        cableVDO1: UInt32?,
        isActiveFlag: Bool = false,
        isOpticalFlag: Bool = false
    ) -> CableEMarkerInfo {
        var rawVDOs: [String] = []
        if let v = idHeaderVDO { rawVDOs.append(String(format: "IDHeader=0x%08X", v)) }
        if let v = certStatVDO { rawVDOs.append(String(format: "CertXID=0x%08X", v)) }
        if let v = productVDO { rawVDOs.append(String(format: "Product=0x%08X", v)) }
        if let v = cableVDO1 { rawVDOs.append(String(format: "CableVDO=0x%08X", v)) }

        let vid: UInt16? = idHeaderVDO.map { UInt16($0 & 0xFFFF) }
        let vendorName = vid.flatMap { USBVendorDatabase.vendorName(for: $0) }
        let pid: UInt16? = productVDO.map { UInt16(($0 >> 16) & 0xFFFF) }
        let xid = certStatVDO

        // ID Header bits 29..27: Product Type (3 = Passive Cable, 4 = Active Cable)
        let productType = idHeaderVDO.map { ($0 >> 27) & 0x7 } ?? 0
        let active = isActiveFlag || (productType == 4)

        var maxA = 3
        var maxV = 20
        var speedLabel = "USB 2.0 (480 Mbps)"
        var lengthHint = "Not reported"

        if let cv = cableVDO1 {
            let isPD2 = (sopRevision == 2)
            let isActiveVDO = (productType == 4)

            // Bits 6..5: VBUS Current Handling Capability (01=3A, 10=5A)
            let curBits = (cv >> 5) & 0x3
            if isActiveVDO && !isPD2 && ((cv >> 4) & 1) == 0 && curBits == 0 {
                maxA = 0
            } else if curBits == 2 {
                maxA = 5
            } else {
                maxA = 3
            }

            // Bits 10..9: Max VBUS Voltage (USB-PD 3.0+ only; reserved in PD 2.0)
            // 00=20V, 01=30V, 10=40V, 11=50V EPR
            if isPD2 {
                maxV = 20
            } else {
                let voltBits = (cv >> 9) & 0x3
                switch voltBits {
                case 1: maxV = 30
                case 2: maxV = 40
                case 3: maxV = 50
                default: maxV = 20
                }
            }

            // Bits 2..0: USB Highest Speed (PD 2.0 defines 0..2; PD 3.0+ adds Gen3/Gen4)
            let speedBits = cv & 0x7
            switch speedBits {
            case 0: speedLabel = "USB 2.0 (480 Mbps)"
            case 1: speedLabel = "USB 3.2 Gen1 (5 Gbps)"
            case 2: speedLabel = "USB 3.2 Gen2 (10 Gbps)"
            case 3: speedLabel = isPD2 ? "USB Speed Code 3" : "USB4 Gen3 / TB4 (40 Gbps)"
            case 4: speedLabel = isPD2 ? "USB Speed Code 4" : "USB4 Gen4 / TB5 (80 Gbps)"
            default: speedLabel = "USB Speed Code \(speedBits)"
            }

            // Bits 16..13: Cable Latency (approx length)
            let latBits = (cv >> 13) & 0xF
            switch latBits {
            case 1: lengthHint = "< 1 m (~10 ns)"
            case 2: lengthHint = "1–2 m (~20 ns)"
            case 3: lengthHint = "2–3 m (~30 ns)"
            case 4: lengthHint = "3–4 m (~40 ns)"
            case 5: lengthHint = "4–5 m (~50 ns)"
            default: break
            }
        }

        let maxW = (maxV >= 50 && maxA >= 5) ? 240 : (maxV * maxA)
        return CableEMarkerInfo(
            portName: portName,
            sopRevision: sopRevision,
            hasEMarker: cableVDO1 != nil || idHeaderVDO != nil,
            vendorID: vid,
            vendorName: vendorName,
            xidCertID: xid,
            productID: pid,
            isActiveCable: active,
            isOpticalCable: isOpticalFlag,
            maxCurrentA: maxA,
            maxVoltageV: maxV,
            maxWatts: maxW,
            ratedSpeedLabel: cableVDO1 != nil ? speedLabel : "No eMarker (3A / 60W max)",
            lengthHint: lengthHint,
            rawVDOs: rawVDOs
        )
    }

    // MARK: - Live IOKit Enumeration

    public static func readAllCableEMarkers() -> [CableEMarkerInfo] {
        var results: [CableEMarkerInfo] = []
        let sopNodes = matchingProperties(className: "IOPortTransportComponentCCUSBPDSOP")
        let sopPrimeNodes = matchingProperties(className: "IOPortTransportComponentCCUSBPDSOPPrime")

        for (_, props) in sopPrimeNodes {
            let desc = (props["Description"] as? String) ?? "USB-C Port"
            let portName = desc.split(separator: "/").first.map(String.init) ?? desc
            let rev = (props["Specification Revision"] as? NSNumber)?.intValue
            let vdos = extractVDOs(from: props)
            results.append(decodeCableEMarkerVDOs(
                portName: portName,
                sopRevision: rev,
                idHeaderVDO: vdos.idHeader,
                certStatVDO: vdos.certStat,
                productVDO: vdos.product,
                cableVDO1: vdos.cable1
            ))
        }

        // Also capture SOP-only ports (unmarked 60W cables or chargers without SOP')
        for (_, props) in sopNodes {
            let desc = (props["Description"] as? String) ?? "USB-C Port"
            let portName = desc.split(separator: "/").first.map(String.init) ?? desc
            if results.contains(where: { $0.portName == portName }) { continue }
            let rev = (props["Specification Revision"] as? NSNumber)?.intValue
            let vdos = extractVDOs(from: props)
            results.append(decodeCableEMarkerVDOs(
                portName: portName,
                sopRevision: rev,
                idHeaderVDO: vdos.idHeader,
                certStatVDO: vdos.certStat,
                productVDO: vdos.product,
                cableVDO1: vdos.cable1
            ))
        }

        return results
    }

    public static func readConnectedUSBAndThunderboltDevices() -> [ConnectedUSBDevice] {
        var devices: [ConnectedUSBDevice] = []
        var seen = Set<String>()

        // 1. Live IOUSBHostDevice nodes (excludes built-in root hubs and Apple internal HID when speed == 0)
        for (nodeName, props) in matchingProperties(className: "IOUSBHostDevice") {
            let name = (props["USB Product Name"] as? String)
                ?? (props["kUSBProductString"] as? String)
                ?? nodeName
            if name.localizedCaseInsensitiveContains("Root Hub") || name.localizedCaseInsensitiveContains("VHCI") {
                continue
            }
            let vendor = (props["USB Vendor Name"] as? String) ?? (props["kUSBVendorString"] as? String)
            let speedCode = (props["USBSpeed"] as? NSNumber)?.intValue ?? (props["Device Speed"] as? NSNumber)?.intValue ?? -1
            let (speedLabel, speedMbps) = mapUSBSpeedCode(speedCode)
            let currentMa = (props["kUSBBusPowerAvailable"] as? NSNumber)?.intValue
                ?? (props["Bus Power Available"] as? NSNumber)?.intValue
            let locID = (props["locationID"] as? NSNumber)?.uint32Value ?? 0
            let portNum = Int((locID >> 24) & 0xF)
            let id = "\(name)-\(locID)"
            guard !seen.contains(id) else { continue }
            seen.insert(id)

            let bottleneck: String? = (speedMbps > 0 && speedMbps <= 480 && (name.localizedCaseInsensitiveContains("SSD") || name.localizedCaseInsensitiveContains("NVMe") || name.localizedCaseInsensitiveContains("Drive") || name.localizedCaseInsensitiveContains("Dock")))
                ? "Connected at USB 2.0 (480 Mbps) — check if a charge-only USB-C cable is bottlenecking this device."
                : nil

            devices.append(ConnectedUSBDevice(
                id: id,
                name: name,
                vendorName: vendor,
                portLabel: portNum > 0 ? "USB Bus \(portNum)" : "USB",
                speedLabel: speedLabel,
                speedMbps: speedMbps,
                busCurrentMa: currentMa,
                isThunderbolt: false,
                bottleneckNote: bottleneck
            ))
        }

        // 2. Live IOThunderboltPort connected links
        for (nodeName, props) in matchingProperties(className: "IOThunderboltPort") {
            let connected = (props["Link Status"] as? NSNumber)?.intValue ?? 0
            let remoteName = (props["Device Name"] as? String) ?? (props["Vendor Name"] as? String)
            guard connected > 1 || remoteName != nil else { continue }
            let speedGbps = (props["Current Speed"] as? NSNumber)?.intValue ?? 40
            let id = "tb-\(nodeName)-\(connected)"
            guard !seen.contains(id) else { continue }
            seen.insert(id)
            devices.append(ConnectedUSBDevice(
                id: id,
                name: remoteName ?? "Thunderbolt / USB4 Link",
                vendorName: props["Vendor Name"] as? String,
                portLabel: nodeName,
                speedLabel: "\(speedGbps) Gbps (Thunderbolt / USB4)",
                speedMbps: speedGbps * 1000,
                busCurrentMa: nil,
                isThunderbolt: true,
                bottleneckNote: nil
            ))
        }

        return devices.sorted { $0.speedMbps > $1.speedMbps }
    }

    public static func readUSBHostPortHealth() -> [USBHostPortHealth] {
        let hostPorts = matchingProperties(className: "AppleUSBHostPort")
        return parseUSBHostPortHealth(entries: hostPorts)
    }

    public static func parseUSBHostPortHealth(entries: [(String, [String: Any])]) -> [USBHostPortHealth] {
        struct Acc {
            var wakeLimit: Int = 0
            var sleepLimit: Int = 0
            var connects: Int = 0
            var overcurrents: Int = 0
            var usb3Fails: Int = 0
            var enumFails: Int = 0
            var addrFails: Int = 0
            var remoteWakes: Int = 0
            var powerStateSummary: String? = nil
        }

        var byPort: [Int: Acc] = [:]
        for (_, props) in entries {
            let portType = (props["PortType"] as? NSNumber)?.intValue ?? 0
            let usbCPortNum: Int = {
                if let data = props["usb-c-port-number"] as? Data, data.count >= 1 {
                    return Int(data[0])
                }
                if let n = props["PortNumber"] as? NSNumber {
                    return n.intValue
                }
                return 0
            }()
            // Filter to external USB-C / Type-A host ports with valid port numbers
            guard usbCPortNum > 0, portType == 2 || props["usb-c-port-number"] != nil || (props["kUSBWakePortCurrentLimit"] as? NSNumber)?.intValue ?? 0 >= 900 else {
                continue
            }

            var acc = byPort[usbCPortNum] ?? Acc()
            let wakeLim = (props["kUSBWakePortCurrentLimit"] as? NSNumber)?.intValue ?? 0
            let sleepLim = (props["kUSBSleepPortCurrentLimit"] as? NSNumber)?.intValue ?? 0
            acc.wakeLimit = max(acc.wakeLimit, wakeLim)
            acc.sleepLimit = max(acc.sleepLimit, sleepLim)

            if let stats = props["port-statistics"] as? [String: Any] {
                acc.connects += (stats["kPortStatConnectCount"] as? NSNumber)?.intValue ?? 0
                acc.overcurrents += (stats["kPortStatOverCurrentCount"] as? NSNumber)?.intValue ?? 0
                acc.usb3Fails += (stats["kPortStatUSB3LinkFailureCount"] as? NSNumber)?.intValue ?? 0
                acc.enumFails += (stats["kPortStatEnumerationFailureCount"] as? NSNumber)?.intValue ?? 0
                acc.addrFails += (stats["kPortStatAddressFailureCount"] as? NSNumber)?.intValue ?? 0
                acc.remoteWakes += (stats["kPortStatRemoteWakeCount"] as? NSNumber)?.intValue ?? 0
                if let pState = stats["kPortStatPowerStateTime"] as? [String: Any], acc.powerStateSummary == nil {
                    let onStr = extractPct(pState["kPowerStateOn"] as? String)
                    let suspStr = extractPct(pState["kPowerStateSuspended"] as? String)
                    let offStr = extractPct(pState["kPowerStateOff"] as? String)
                    let parts = [
                        onStr.map { "On \($0)" },
                        suspStr.map { "Susp \($0)" },
                        offStr.map { "Off \($0)" }
                    ].compactMap { $0 }
                    if !parts.isEmpty {
                        acc.powerStateSummary = parts.joined(separator: " · ")
                    }
                }
            }
            byPort[usbCPortNum] = acc
        }

        return byPort.keys.sorted().map { num in
            let acc = byPort[num]!
            return USBHostPortHealth(
                portLabel: "USB-C@\(num)",
                usbCPortNumber: num,
                wakeCurrentLimitMa: acc.wakeLimit,
                sleepCurrentLimitMa: acc.sleepLimit,
                connectCount: acc.connects,
                overcurrentCount: acc.overcurrents,
                usb3LinkFailureCount: acc.usb3Fails,
                enumerationFailureCount: acc.enumFails,
                addressFailureCount: acc.addrFails,
                remoteWakeCount: acc.remoteWakes,
                powerStateSummary: acc.powerStateSummary
            )
        }
    }

    private static func extractPct(_ raw: String?) -> String? {
        guard let raw, let open = raw.firstIndex(of: "("), let close = raw.firstIndex(of: ")"), close > open else {
            return nil
        }
        return String(raw[raw.index(after: open)..<close])
    }

    private static func mapUSBSpeedCode(_ code: Int) -> (String, Int) {
        switch code {
        case 0: return ("USB 1.1 Low (1.5 Mbps)", 2)
        case 1: return ("USB 1.1 Full (12 Mbps)", 12)
        case 2: return ("USB 2.0 High (480 Mbps)", 480)
        case 3: return ("USB 3.2 Gen1 (5 Gbps)", 5000)
        case 4: return ("USB 3.2 Gen2 (10 Gbps)", 10000)
        case 5: return ("USB 3.2 Gen2×2 (20 Gbps)", 20000)
        default: return ("USB Active", 480)
        }
    }

    private static func extractVDOs(from props: [String: Any]) -> (idHeader: UInt32?, certStat: UInt32?, product: UInt32?, cable1: UInt32?) {
        func u32(_ keys: [String]) -> UInt32? {
            for k in keys {
                if let n = props[k] as? NSNumber { return UInt32(truncatingIfNeeded: n.uint64Value) }
            }
            return nil
        }
        return (
            idHeader: u32(["IDHeaderVDO", "ID Header VDO", "IdHeaderVdo"]),
            certStat: u32(["CertStatVDO", "Cert Stat VDO", "CertStatVdo"]),
            product: u32(["ProductVDO", "Product VDO", "ProductVdo"]),
            cable1: u32(["ProductTypeVDO1", "CableVDO", "Cable VDO", "Product Type VDO 1"])
        )
    }

    private static func matchingProperties(className: String) -> [(String, [String: Any])] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iter) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iter) }
        var out: [(String, [String: Any])] = []
        while case let svc = IOIteratorNext(iter), svc != 0 {
            defer { IOObjectRelease(svc) }
            var cName = [CChar](repeating: 0, count: 128)
            _ = IORegistryEntryGetName(svc, &cName)
            let name = String(decoding: cName.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            var unmanaged: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(svc, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = unmanaged?.takeRetainedValue() as? [String: Any] {
                out.append((name, dict))
            }
        }
        return out
    }
}
