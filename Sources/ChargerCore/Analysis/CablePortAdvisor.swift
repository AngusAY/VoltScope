import Foundation

// MARK: - Cable & Port Advisor + Spec-Honesty Check

public struct CableAdvice: Sendable, Codable, Hashable {
    public let cableTier: String
    public let estimatedCurrentRatingA: Int?
    public let isBottlenecked: Bool
    public let orientation: String
    public let specHonestyStatus: String
    public let findings: [String]
}

public enum CablePortAdvisor {
    public static func analyze(
        snapshot: ChargerSnapshot,
        cableEMarkers: [CableEMarkerInfo] = []
    ) -> CableAdvice {
        guard snapshot.isExternalConnected else {
            return CableAdvice(
                cableTier: L10n.tr("No Cable Active"),
                estimatedCurrentRatingA: nil,
                isBottlenecked: false,
                orientation: "—",
                specHonestyStatus: L10n.tr("Connect a charger to inspect cable & spec honesty."),
                findings: []
            )
        }

        let port = snapshot.activePowerPort
        let pc = snapshot.activePortController
        let rdo = pc?.activeContractRdo
        let pdos = pc?.decodedPDOs ?? []
        let maxCurrentA = rdo?.operatingCurrentA ?? pdos.map(\.maxCurrentA).max() ?? (Double(snapshot.adapter?.currentMa ?? 0) / 1000.0)
        let maxVoltageV = rdo?.operatingVoltageV ?? pdos.map(\.maxVoltageV).max() ?? (Double(snapshot.adapter?.voltageMv ?? 0) / 1000.0)

        let matchedMarker: CableEMarkerInfo? = {
            guard !cableEMarkers.isEmpty else { return nil }
            if let port {
                if let exact = cableEMarkers.first(where: { $0.portName == port.name || $0.portName == port.id }) {
                    return exact
                }
                let shortName = port.name.replacingOccurrences(of: "Port-", with: "")
                if let partial = cableEMarkers.first(where: { $0.portName.contains(shortName) }) {
                    return partial
                }
            }
            return cableEMarkers.first(where: \.hasEMarker)
        }()

        var findings: [String] = []
        let cableTier: String
        let ratingA: Int?
        var bottlenecked = false

        if port?.portType == "MagSafe 3" || snapshot.adapter?.familyCode == 0xE000400C {
            cableTier = maxVoltageV >= 27.5 ? L10n.tr("MagSafe 3 EPR (140W)") : L10n.tr("MagSafe 3 (Up to 140W)")
            ratingA = 5
            findings.append(L10n.tr("MagSafe 3 magnetic cable detected."))
        } else if let marker = matchedMarker, marker.hasEMarker {
            ratingA = marker.maxCurrentA
            if marker.maxWatts >= 240 || marker.maxVoltageV >= 50 {
                cableTier = L10n.tr("240W EPR eMarked USB-C (%dA)", marker.maxCurrentA)
            } else if marker.maxCurrentA >= 5 {
                cableTier = L10n.tr("%dW eMarked USB-C (5A)", marker.maxWatts)
            } else {
                cableTier = L10n.tr("%dW eMarked USB-C (%dA)", marker.maxWatts, marker.maxCurrentA)
            }
            let vendorNote = marker.vendorName.map { " · \($0)" } ?? ""
            findings.append(L10n.tr("SOP' eMarker verified: %dW (%dV/%dA), %@%@.", marker.maxWatts, marker.maxVoltageV, marker.maxCurrentA, marker.ratedSpeedLabel, vendorNote))
            if marker.isUSBIFCertified {
                findings.append(L10n.tr("USB-IF XID certification present."))
            }
            if marker.maxCurrentA < 5 && snapshot.macProfile.fastChargeTargetWatts >= 90 {
                bottlenecked = true
                findings.append(L10n.tr("eMarker limits cable to %dA (%dW). Use a 5A 100W/240W cable for full fast-charge speed.", marker.maxCurrentA, marker.maxWatts))
            } else if marker.maxCurrentA >= 5 && maxCurrentA > 0 && maxCurrentA <= 3.1 && Double(snapshot.adapter?.watts ?? 0) <= 65 {
                findings.append(L10n.tr("Cable supports %dW (5A); current %dW cap is from the charger/port, not the cable.", marker.maxWatts, snapshot.adapter?.watts ?? 0))
            }
        } else if maxVoltageV >= 27.5 {
            cableTier = L10n.tr("240W EPR eMarked USB-C (5A)")
            ratingA = 5
            findings.append(L10n.tr("Extended Power Range (>20V) negotiated — 240W EPR cable verified."))
        } else if maxCurrentA > 3.1 {
            cableTier = L10n.tr("100W+ eMarked USB-C (5A)")
            ratingA = 5
            findings.append(L10n.tr("5A eMarker active (%.2f A negotiated).", maxCurrentA))
        } else if maxCurrentA > 0 {
            cableTier = L10n.tr("60W Standard USB-C (3A)")
            ratingA = 3
            if snapshot.macProfile.fastChargeTargetWatts >= 90 {
                bottlenecked = true
                findings.append(L10n.tr("Limited to 3A (60W max at 20V). Upgrade to a 5A 100W/240W eMarked cable for full speed."))
            }
        } else {
            cableTier = L10n.tr("Unknown Cable")
            ratingA = nil
        }

        if port?.activeCable == true || matchedMarker?.isActiveCable == true {
            findings.append(L10n.tr("Active / signal-conditioned cable reported."))
        }
        if port?.opticalCable == true || matchedMarker?.isOpticalCable == true {
            findings.append(L10n.tr("Optical cable reported."))
        }
        if let auth = port?.authenticationStatus, !auth.isEmpty {
            findings.append(L10n.tr("Port authentication: %@", auth))
        }

        // Spec-Honesty Check: distinguish normal Mac ceiling & 3A cable cap from genuine adapter mismatch
        let adapterW = Double(snapshot.adapter?.watts ?? 0)
        let pdoMaxW = pdos.map(\.maxWatts).max() ?? 0
        let macMaxInputW = Double(snapshot.macProfile.supportsEPR140W ? 140 : max(snapshot.macProfile.fastChargeTargetWatts, 96))
        let honesty: String
        if adapterW > 0 && pdoMaxW > 0 && adapterW > pdoMaxW + 10 {
            honesty = L10n.tr("Spec mismatch: Adapter reports %.0f W, but advertised PDOs max out at %.0f W.", adapterW, pdoMaxW)
        } else if adapterW > 0 && pdoMaxW > adapterW + 10 {
            if ratingA == 3 && adapterW <= 62 {
                honesty = L10n.tr("Cable-capped: Charger advertises %.0f W, but a 3A cable limits negotiation to %.0f W.", pdoMaxW, adapterW)
            } else if adapterW >= Double(snapshot.macProfile.fastChargeTargetWatts) - 6 || adapterW >= macMaxInputW - 6 {
                honesty = L10n.tr("Matches spec: Charger offers up to %.0f W; %@ negotiated %.0f W (Mac input limit).", pdoMaxW, snapshot.macProfile.displayName, adapterW)
            } else if snapshot.adapter?.sharedSource == true {
                honesty = L10n.tr("Shared multi-port adapter: %.0f W negotiated from %.0f W PDO ceiling (other port may be sharing power).", adapterW, pdoMaxW)
            } else {
                honesty = L10n.tr("Negotiated %.0f W vs %.0f W PDO ceiling (possible hub, cable cap, or thermal/port limit).", adapterW, pdoMaxW)
            }
        } else if snapshot.adapter?.sharedSource == true {
            honesty = L10n.tr("Shared multi-port adapter — wattage may split when another device connects.")
        } else {
            honesty = L10n.tr("Matches spec: Negotiated power aligns with advertised profiles.")
        }

        return CableAdvice(
            cableTier: cableTier,
            estimatedCurrentRatingA: ratingA,
            isBottlenecked: bottlenecked,
            orientation: port?.plugOrientation ?? L10n.tr("Not reported"),
            specHonestyStatus: honesty,
            findings: findings
        )
    }
}

// MARK: - "What Else Can This Power?" Device Compatibility Matrix

public struct DeviceCompatibilityEntry: Sendable, Codable, Identifiable, Hashable {
    public var id: String { deviceName }
    public let deviceName: String
    public let category: String
    public let requiredProfile: String
    public let verdict: String // "Fast Charge", "Standard", "Slow / Trickle", "Incompatible"
    public let detail: String

    public var localizedVerdict: String {
        L10n.tr(verdict)
    }

    public var localizedCategory: String {
        L10n.tr(category)
    }
}

public enum DeviceCompatibilityMatrix {
    public static func evaluate(
        pdos: [DecodedPDO],
        negotiatedWatts: Double,
        customDevices: [CustomDeviceSpec] = []
    ) -> [DeviceCompatibilityEntry] {
        let maxW = max(negotiatedWatts, pdos.map(\.maxWatts).max() ?? 0)
        let has9V = pdos.contains { abs($0.maxVoltageV - 9.0) < 0.8 || ($0.isProgrammable && $0.minVoltageV <= 9 && $0.maxVoltageV >= 9) }
        let has15V = pdos.contains { abs($0.maxVoltageV - 15.0) < 0.8 }
        let has20V = pdos.contains { abs($0.maxVoltageV - 20.0) < 1.0 }
        let has28V = pdos.contains { $0.maxVoltageV >= 27.5 }
        let hasPPS = pdos.contains { $0.supplyType == .sprPPS }
        let has45WPPS = pdos.contains { $0.supplyType == .sprPPS && $0.maxVoltageV >= 10.9 && $0.maxCurrentA >= 4.0 }
        let hasAVS = pdos.contains { $0.supplyType == .sprAVS || $0.supplyType == .eprAVS }

        var entries: [DeviceCompatibilityEntry] = customDevices.map { dev in
            let reqV = max(5.0, dev.requiredVoltageV)
            let reqW = max(1.0, dev.requiredWatts)
            let hasVoltage = reqV <= 5.5 || pdos.contains { pdo in
                abs(pdo.maxVoltageV - reqV) < 1.0 || (pdo.isProgrammable && pdo.minVoltageV <= reqV && pdo.maxVoltageV >= reqV)
            }
            let ppsOK = !dev.requiresPPS || hasPPS
            let verdict: String
            let detail: String
            if hasVoltage && maxW >= reqW * 0.92 && ppsOK {
                verdict = "Fast Charge"
                detail = String(format: "Custom device met: supports %.0fV / %.0fW%@.", reqV, reqW, dev.requiresPPS ? " + PPS" : "")
            } else if hasVoltage && maxW >= reqW * 0.5 {
                verdict = "Standard"
                detail = !ppsOK
                    ? "Voltage/wattage met, but charger lacks requested PPS profile."
                    : String(format: "Charger max %.0f W is below %.0f W target; will charge slower.", maxW, reqW)
            } else if maxW >= 5 {
                verdict = "Slow / Trickle"
                detail = !hasVoltage
                    ? String(format: "Missing %.0fV PDO; device will fall back to lower voltage.", reqV)
                    : String(format: "Charger max %.0f W is well below %.0f W target.", maxW, reqW)
            } else {
                verdict = "Incompatible"
                detail = "No active charger PDOs available."
            }
            return DeviceCompatibilityEntry(
                deviceName: "\(dev.name) ★",
                category: dev.category,
                requiredProfile: String(format: "%.0fV @ %.0fW%@", reqV, reqW, dev.requiresPPS ? " (PPS)" : ""),
                verdict: verdict,
                detail: detail
            )
        }

        entries.append(contentsOf: [
            DeviceCompatibilityEntry(
                deviceName: "iPhone 15 / 16 / 17 Series",
                category: "Phone",
                requiredProfile: "9V @ 3A (27–35W) / PPS",
                verdict: (has9V && maxW >= 27) ? "Fast Charge" : (maxW >= 15 ? "Standard" : "Slow / Trickle"),
                detail: hasPPS ? "Full fast-charge with PPS thermal efficiency." : (has9V ? "Standard USB-PD 9V fast charge." : "5V fallback only.")
            ),
            DeviceCompatibilityEntry(
                deviceName: "iPad Pro (M4)",
                category: "Tablet",
                requiredProfile: "15V / 20V @ 30–45W",
                verdict: (maxW >= 35 && (has15V || has20V)) ? "Fast Charge" : (maxW >= 18 ? "Standard" : "Slow / Trickle"),
                detail: maxW >= 35 ? "Full-speed charging while in use." : "Charges slowly under display load."
            ),
            DeviceCompatibilityEntry(
                deviceName: "MacBook Air (M2/M3/M4)",
                category: "Laptop",
                requiredProfile: "20V @ 67–70W Fast Charge",
                verdict: (has20V && maxW >= 65) ? "Fast Charge" : ((has20V && maxW >= 30) ? "Standard" : "Slow / Trickle"),
                detail: maxW >= 65 ? "Supports 50% in ~30 min fast charge." : "Usable, but slower than 67W target."
            ),
            DeviceCompatibilityEntry(
                deviceName: "MacBook Pro 14\" (M1–M4 Pro/Max)",
                category: "Laptop",
                requiredProfile: "20V @ 96W (5A eMarker)",
                verdict: (has20V && maxW >= 90) ? "Fast Charge" : ((has20V && maxW >= 60) ? "Standard" : "Slow / Trickle"),
                detail: maxW >= 90 ? "Full 96W fast-charge headroom." : "May hold or slowly drain under heavy load."
            ),
            DeviceCompatibilityEntry(
                deviceName: "MacBook Pro 16\" (M1–M4 Pro/Max)",
                category: "Laptop",
                requiredProfile: "28V @ 5A (140W EPR)",
                verdict: (has28V && maxW >= 135) ? "Fast Charge" : ((has20V && maxW >= 90) ? "Standard" : "Slow / Trickle"),
                detail: has28V ? "Full 140W EPR fast charge." : (maxW >= 90 ? "Limited to 96–100W SPR." : "Underpowered for 16\" Pro.")
            ),
            DeviceCompatibilityEntry(
                deviceName: "Steam Deck / ROG Ally / Switch",
                category: "Handheld",
                requiredProfile: "15V @ 3A (45W) / 20V 65W",
                verdict: (has15V && maxW >= 45) ? "Fast Charge" : (maxW >= 25 ? "Standard" : "Slow / Trickle"),
                detail: has15V ? "15V PDO present for dock & handheld charging." : "Missing 15V PDO; handheld may fall back."
            ),
            DeviceCompatibilityEntry(
                deviceName: "Samsung Galaxy S24/S25 Ultra",
                category: "Phone",
                requiredProfile: "SPR PPS 3.3–11V @ 4.05–5A (45W)",
                verdict: has45WPPS ? "Fast Charge" : (hasPPS ? "Standard" : (has9V ? "Standard" : "Slow / Trickle")),
                detail: has45WPPS
                    ? "11V ≥4A PPS detected for 45W Super Fast Charging 2.0."
                    : (hasPPS ? "PPS limited to <4A (~25W Super Fast Charging)." : (hasAVS ? "SPR AVS detected (no PPS)." : "No PPS PDO — capped at standard PD."))
            )
        ])
        return entries
    }
}
