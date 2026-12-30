import ChargerCore
import SwiftUI

struct CablesPortsView: View {
    let monitor: PowerTelemetryMonitor
    @State private var selectedPortID: String?

    private var selectedPort: PortHardwareSnapshot? {
        if let id = selectedPortID, let found = monitor.snapshot.ports.first(where: { $0.id == id }) {
            return found
        }
        return monitor.snapshot.activePowerPort ?? monitor.snapshot.ports.first
    }

    /// Only 14"/16" Apple Silicon MacBook Pros use the MagSafe + 2 left USB-C / 1 right USB-C + HDMI + SD layout.
    private var supportsDualEdgeChassisMap: Bool {
        let name = monitor.snapshot.macProfile.displayName
        return (name.contains("MacBook Pro 14\"") || name.contains("MacBook Pro 16\""))
            && !name.contains("Intel")
            && !leftEdgePorts.isEmpty
            && !rightEdgePorts.isEmpty
    }

    private var leftEdgePorts: [PortHardwareSnapshot] {
        monitor.snapshot.ports.filter { p in
            p.portType == "MagSafe 3"
                || p.name.hasSuffix("@1") && p.portType == "USB-C"
                || p.name.hasSuffix("@2") && p.portType == "USB-C"
        }
    }

    private var rightEdgePorts: [PortHardwareSnapshot] {
        let leftIDs = Set(leftEdgePorts.map(\.id))
        return monitor.snapshot.ports.filter { !leftIDs.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 1. Interactive Physical MacBook Port Map (Left Edge / Right Edge)
                InstrumentSection(
                    L10n.tr("Mac Ports"),
                    trailing: L10n.tr("%@ · Click a port to inspect", activePortSummary),
                    helpTerm: .orientation
                ) {
                    if monitor.snapshot.ports.isEmpty {
                        Text(L10n.tr("Physical port enumeration is not reported by this Mac."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if supportsDualEdgeChassisMap {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .top, spacing: 14) {
                                // Left Edge
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "arrow.left.to.line")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        Text(L10n.tr("LEFT CHASSIS EDGE"))
                                            .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                    HStack(spacing: 8) {
                                        ForEach(leftEdgePorts) { port in
                                            interactivePortTile(port)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                if !rightEdgePorts.isEmpty {
                                    VStack(spacing: 4) {
                                        Image(systemName: "laptopcomputer")
                                            .font(.title3)
                                            .foregroundStyle(.tertiary)
                                        Text(monitor.snapshot.macModel)
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .frame(width: 64)
                                    .padding(.top, 18)

                                    // Right Edge
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 5) {
                                            Text(L10n.tr("RIGHT CHASSIS EDGE"))
                                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                                .foregroundStyle(.secondary)
                                            Image(systemName: "arrow.right.to.line")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        HStack(spacing: 8) {
                                            ForEach(rightEdgePorts) { port in
                                                interactivePortTile(port)
                                            }
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 155, maximum: 220), spacing: 8)], spacing: 8) {
                            ForEach(monitor.snapshot.ports) { port in
                                interactivePortTile(port)
                            }
                        }
                    }
                }

                // 2. Selected Port Live Connector Pinout & Electrical Signal Diagram
                if let port = selectedPort {
                    let isSupplyingPower = monitor.snapshot.isExternalConnected && monitor.snapshot.activePowerPort?.id == port.id
                    let pc = monitor.snapshot.portController(for: port)

                    InstrumentSection(
                        "\(port.name.replacingOccurrences(of: "Port-", with: "")) — Live Connector Pinout & Signal Schematic",
                        trailing: isSupplyingPower
                            ? String(format: "LIVE POWER · %.1f W", monitor.snapshot.liveInputWatts)
                            : (port.active ? "ACTIVE" : "UNPLUGGED"),
                        helpTerm: .pinLanes
                    ) {
                        VStack(alignment: .leading, spacing: 10) {
                            if port.portType == "MagSafe 3" || port.portType == "MagSafe" {
                                magSafePinoutStrip(port: port, isSupplyingPower: isSupplyingPower)
                            } else if port.portType == "USB-C" {
                                usbCPinoutStrip(port: port, isSupplyingPower: isSupplyingPower)
                            } else {
                                HStack(spacing: 10) {
                                    StatusBadge(text: port.active ? "Active" : "Empty", color: port.active ? .green : .secondary)
                                    Text("Supported transports: \(port.transportsSupported.isEmpty ? port.portType : port.transportsSupported.joined(separator: ", "))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            // Extra port metadata (Auth, Overcurrent, Plug Events, DP Pin Assignment)
                            let hasPortMeta = port.authenticationStatus != nil
                                || port.portAuthenticated != nil
                                || port.overcurrentCount != nil
                                || port.plugEventCount != nil
                                || port.displayPortPinAssignment != nil
                            if hasPortMeta {
                                HStack(spacing: 14) {
                                    if let auth = port.authenticationStatus, !auth.isEmpty {
                                        Text("Auth: \(auth)")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    } else if let pa = port.portAuthenticated {
                                        Text("Port Auth: \(pa ? "Verified" : "Unverified")")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(pa ? .green : .secondary)
                                    }
                                    if let oc = port.overcurrentCount {
                                        Text("Overcurrent: \(oc)")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(oc > 0 ? .red : .secondary)
                                    }
                                    if let pe = port.plugEventCount {
                                        Text("Plug Events: \(pe)")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    if let dp = port.displayPortPinAssignment, !dp.isEmpty {
                                        Text("DP Pin Assignment: \(dp)")
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                            }

                            // Bound Port Controller Contract Summary (strictly distinguishing Live vs Cached!)
                            if let pc {
                                Divider()
                                HStack(spacing: 10) {
                                    let isLive = monitor.snapshot.isPortControllerLive(pc.portIndex)
                                    StatusBadge(
                                        text: isLive ? "Live USB-PD Contract" : "Last Cached Contract (Port Unplugged)",
                                        color: isLive ? .green : .secondary
                                    )
                                    if let rdo = pc.activeContractRdo {
                                        Text(String(
                                            format: "RDO %@ (PDO #%d · %.2f V @ %.2f A · %.1f W)",
                                            rdo.rawHex, rdo.objectPosition,
                                            rdo.operatingVoltageV ?? 0, rdo.operatingCurrentA ?? 0, rdo.operatingPowerW ?? 0
                                        ))
                                        .font(.system(.caption, design: .monospaced))
                                        .monospacedDigit()
                                    } else {
                                        Text("\(pc.decodedPDOs.count) PDO(s) recorded · No RDO")
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("Faults: \(pc.totalFaultCount)")
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(pc.totalFaultCount > 0 ? .orange : .secondary)
                                }
                            }
                        }
                    }
                }

                // 3. Cable eMarker & Speed Capability Inspector (SOP / SOP')
                InstrumentSection(
                    L10n.tr("Cable eMarker, Certification & Speed Rating (SOP / SOP')"),
                    trailing: L10n.tr("%d active link(s)", monitor.extended.cableEMarkers.count),
                    helpTerm: .emarker
                ) {
                    if monitor.extended.cableEMarkers.isEmpty {
                        Text(L10n.tr("No active USB-PD SOP/SOP' cable link detected. Plug a USB-C charger, dock, or high-speed cable into any USB-C port to inspect its eMarker chip, 3A/5A current rating, and data speed tier."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(monitor.extended.cableEMarkers, id: \.portName) { m in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(m.portName.replacingOccurrences(of: "Port-", with: ""))
                                            .font(.subheadline.weight(.semibold))
                                        StatusBadge(
                                            text: m.hasEMarker ? L10n.tr("eMarker Verified") : L10n.tr("No eMarker (60W / 3A Cap)"),
                                            color: m.hasEMarker ? .green : .orange
                                        )
                                        if m.isUSBIFCertified {
                                            StatusBadge(text: "USB-IF XID", color: .accentColor)
                                        }
                                        Spacer()
                                        if let rev = m.sopRevision {
                                            Text("USB-PD \(rev).0")
                                                .font(.system(.caption, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    HStack(spacing: 16) {
                                        KeyValueRow(L10n.tr("Power Rating"), "\(m.maxWatts) W (\(m.maxVoltageV)V @ \(m.maxCurrentA)A)")
                                        KeyValueRow(L10n.tr("Data Speed Rating"), m.ratedSpeedLabel)
                                    }
                                    HStack(spacing: 16) {
                                        KeyValueRow(L10n.tr("Cable Construction"), m.isOpticalCable ? L10n.tr("Optical Active") : (m.isActiveCable ? L10n.tr("Active Electronic") : L10n.tr("Passive Copper")))
                                        KeyValueRow(
                                            L10n.tr("USB-IF XID / Vendor"),
                                            m.xidCertID.map { String(format: "0x%08X · %@", $0, m.vendorName ?? L10n.tr("Unknown")) } ?? (m.vendorName ?? L10n.tr("Not reported")),
                                            helpTerm: .xid
                                        )
                                    }
                                    if m.lengthHint != "Not reported" {
                                        KeyValueRow(L10n.tr("Est. Cable Length (Latency)"), m.lengthHint)
                                    }
                                    if !m.rawVDOs.isEmpty {
                                        Text(m.rawVDOs.joined(separator: "  ·  "))
                                            .font(.system(.caption2, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(10)
                                .background(Color(nsColor: .windowBackgroundColor))
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
                                )
                            }
                        }
                    }
                }

                // 4. Connected USB & Thunderbolt Devices
                InstrumentSection(
                    "Connected USB & Thunderbolt Devices (Live Data Speed)",
                    trailing: "\(monitor.extended.connectedDevices.count) connected",
                    helpTerm: .dpAltMode
                ) {
                    if monitor.extended.connectedDevices.isEmpty {
                        Text("No external USB or Thunderbolt data devices currently attached.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Table(monitor.extended.connectedDevices) {
                            TableColumn("Device", value: \.name)
                                .width(min: 140, ideal: 200)
                            TableColumn("Port / Bus", value: \.portLabel)
                                .width(min: 80, ideal: 110)
                            TableColumn("Negotiated Speed") { d in
                                StatusBadge(
                                    text: d.speedLabel,
                                    color: d.speedMbps >= 10000 ? .green : (d.speedMbps >= 5000 ? .accentColor : .orange)
                                )
                            }
                            .width(min: 155, ideal: 195)
                            TableColumn("Bus Power") { d in
                                Text(d.busCurrentMa.map { "\($0) mA" } ?? "—")
                                    .font(.system(.caption, design: .monospaced))
                                    .monospacedDigit()
                            }
                            .width(80)
                            TableColumn("Bottleneck / Notes") { d in
                                Text(d.bottleneckNote ?? (d.isThunderbolt ? "Direct PCIe / DP Tunnel" : "Nominal"))
                                    .font(.caption)
                                    .foregroundStyle(d.bottleneckNote != nil ? .orange : .secondary)
                            }
                        }
                        .tableStyle(.inset(alternatesRowBackgrounds: true))
                        .frame(minHeight: 130, maxHeight: 200)
                    }
                }

                // 4.5 USB Port Power-Out Budget & Link Error Health (AppleUSBHostPort)
                usbHostPortsSection

                // 5. All Built-In Ports Hardware Details Table
                builtInPortsSection

                // 6. Port Controller Fault Counters & Election Diagnostics
                portControllerFaultsSection
            }
            .padding(16)
        }
        .onAppear {
            if selectedPortID == nil {
                selectedPortID = monitor.snapshot.activePowerPort?.id ?? monitor.snapshot.ports.first?.id
            }
        }
        .onChange(of: monitor.snapshot.activePowerPort?.id) { _, newActiveID in
            if let newActiveID {
                selectedPortID = newActiveID
            }
        }
    }

    private var activePortSummary: String {
        if let active = monitor.snapshot.activePowerPort {
            return "Power In: \(active.name.replacingOccurrences(of: "Port-", with: ""))"
        }
        return "On Battery"
    }

    private func interactivePortTile(_ port: PortHardwareSnapshot) -> some View {
        let isSelected = (selectedPort?.id == port.id)
        let isSupplyingPower = monitor.snapshot.isExternalConnected && monitor.snapshot.activePowerPort?.id == port.id
        let marker = monitor.extended.cableEMarkers.first { $0.portName == port.name }
        let isSourcing = port.active && !isSupplyingPower

        return Button {
            selectedPortID = port.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(isSupplyingPower ? Color.green : (port.active ? Color.accentColor : Color(nsColor: .tertiaryLabelColor)))
                        .frame(width: 7, height: 7)
                    Text(port.name.replacingOccurrences(of: "Port-", with: ""))
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if isSupplyingPower {
                        Text("SINK")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.18))
                            .foregroundStyle(.green)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    } else if isSourcing {
                        Text("SRC")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.16))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                }
                if isSupplyingPower {
                    let vbus = monitor.snapshot.liveVbusVolts.map { String(format: " · %.1fV", $0) } ?? ""
                    Text(String(format: "%.1f W%@", monitor.snapshot.liveInputWatts, vbus))
                        .font(.system(.caption2, design: .monospaced).weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.green)
                        .lineLimit(1)
                } else {
                    Text(port.active ? (marker?.ratedSpeedLabel ?? port.plugOrientation ?? "Connected") : "Empty")
                        .font(.caption2)
                        .foregroundStyle(port.active ? .primary : .secondary)
                        .lineLimit(1)
                }
                Text(port.transportsActive.isEmpty ? port.portType : port.transportsActive.joined(separator: " · "))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(port.active ? Color.accentColor : .secondary)
                    .lineLimit(1)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected
                    ? Color.accentColor.opacity(0.12)
                    : (isSupplyingPower ? Color.green.opacity(0.06) : Color(nsColor: .windowBackgroundColor))
            )
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(
                        isSelected ? Color.accentColor : (isSupplyingPower ? Color.green.opacity(0.55) : Color(nsColor: .separatorColor)),
                        lineWidth: isSelected ? 1.5 : 0.5
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func usbCPinoutStrip(port: PortHardwareSnapshot, isSupplyingPower: Bool) -> some View {
        let orient = port.plugOrientation ?? "Unplugged"
        let pins = port.pinConfiguration
        let vbusText: String = isSupplyingPower
            ? String(
                format: "%.1fV · %.2fA",
                monitor.snapshot.liveVbusVolts ?? 0,
                monitor.snapshot.liveIbusAmps ?? 0
            )
            : "0.0 V"
        let usb2Active = port.transportsActive.contains("USB2")

        let rails: [(String, String, Color)] = [
            ("VBUS", vbusText, isSupplyingPower ? .green : .secondary),
            ("CC1", orient.contains("CC1") ? "Active" : "Idle", orient.contains("CC1") ? .accentColor : .secondary),
            ("CC2", orient.contains("CC2") ? "Active" : "Idle", orient.contains("CC2") ? .accentColor : .secondary),
            ("D+/D-", usb2Active ? "USB 2.0" : "Idle", usb2Active ? .accentColor : .secondary),
            ("TX1", pins?.tx1 ?? "Idle", laneColor(pins?.tx1)),
            ("RX1", pins?.rx1 ?? "Idle", laneColor(pins?.rx1)),
            ("TX2", pins?.tx2 ?? "Idle", laneColor(pins?.tx2)),
            ("RX2", pins?.rx2 ?? "Idle", laneColor(pins?.rx2)),
            ("SBU1", pins?.sbu1 ?? "Idle", laneColor(pins?.sbu1)),
            ("SBU2", pins?.sbu2 ?? "Idle", laneColor(pins?.sbu2))
        ]

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                ForEach(rails, id: \.0) { name, state, tint in
                    let active = tint != .secondary
                    VStack(spacing: 3) {
                        Text(name)
                            .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            .foregroundStyle(active ? tint : .secondary)
                        Text(state)
                            .font(.system(.caption2, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(active ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(active ? tint.opacity(0.11) : Color(nsColor: .windowBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(active ? tint.opacity(0.5) : Color(nsColor: .separatorColor), lineWidth: 0.5)
                    )
                }
            }
            if !port.active && !isSupplyingPower {
                Text("Port is currently empty. Plug a USB-C charger, SSD, or monitor into \(port.name.replacingOccurrences(of: "Port-", with: "")) to see live VBUS power, CC1/CC2 orientation, and SuperSpeed/DisplayPort lanes light up.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if isSupplyingPower && pins == nil {
                Text("Power delivery is active on VBUS + \(orient). High-speed TX/RX data lanes remain idle for a pure power-only charger connection.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func magSafePinoutStrip(port: PortHardwareSnapshot, isSupplyingPower: Bool) -> some View {
        let ledState: String = {
            switch monitor.snapshot.smcSensors.aclcRaw {
            case 0: return "Off"
            case 1: return "System Auto"
            case 3: return "Green (Full)"
            case 4: return "Amber (Charging)"
            default: return "—"
            }
        }()
        let vbusText = isSupplyingPower
            ? String(format: "%.2f V · %.2f A", monitor.snapshot.liveVbusVolts ?? 0, monitor.snapshot.liveIbusAmps ?? 0)
            : "Unplugged"

        let pins: [(String, String, Color)] = [
            ("DC+ VBUS", vbusText, isSupplyingPower ? .green : .secondary),
            ("PD / 1-Wire ID", isSupplyingPower ? "Negotiated" : "Idle", isSupplyingPower ? .accentColor : .secondary),
            ("MagSafe LED (ACLC)", ledState, isSupplyingPower ? .orange : .secondary),
            ("GND Return", isSupplyingPower ? "Connected" : "Open", isSupplyingPower ? .green : .secondary)
        ]

        return HStack(spacing: 8) {
            ForEach(pins, id: \.0) { name, val, tint in
                let active = tint != .secondary
                VStack(spacing: 3) {
                    Text(name)
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(active ? tint : .secondary)
                    Text(val)
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(active ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(active ? tint.opacity(0.10) : Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(active ? tint.opacity(0.45) : Color(nsColor: .separatorColor), lineWidth: 0.5)
                )
            }
        }
    }

    private var usbHostPortsSection: some View {
        InstrumentSection(
            "USB Port Power Output & Link Health",
            trailing: "\(monitor.extended.usbHostPorts.count) port(s)"
        ) {
            if monitor.extended.usbHostPorts.isEmpty {
                Text("Per-port USB host power limits and link statistics are not reported by this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Shows how much power each Mac USB-C port can supply to accessories (USB lights, fans, phones, SSDs), power-state suspend %, remote wakeups, and cumulative USB-3 / overcurrent error counters.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Table(monitor.extended.usbHostPorts) {
                        TableColumn("Port") { hp in
                            Text(hp.portLabel).font(.system(.body, design: .monospaced).weight(.medium))
                        }
                        .width(min: 78, ideal: 90)
                        TableColumn("Max Output (Wake/Sleep)") { hp in
                            Text(String(format: "%d mA (%.0f W) / %d mA", hp.wakeCurrentLimitMa, hp.maxOutputWatts, hp.sleepCurrentLimitMa))
                                .font(.system(.caption, design: .monospaced))
                                .monospacedDigit()
                        }
                        .width(min: 155, ideal: 180)
                        TableColumn("Connects") { hp in
                            Text("\(hp.connectCount)")
                                .font(.system(.body, design: .monospaced))
                                .monospacedDigit()
                        }
                        .width(68)
                        TableColumn("OC / USB3 / Enum") { hp in
                            Text("\(hp.overcurrentCount) / \(hp.usb3LinkFailureCount) / \(hp.enumerationFailureCount + hp.addressFailureCount)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(hp.overcurrentCount > 0 ? Color.red : (hp.totalErrorCount > 0 ? Color.orange : Color.secondary))
                        }
                        .width(min: 105, ideal: 120)
                        TableColumn("Remote Wakes") { hp in
                            Text("\(hp.remoteWakeCount)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(hp.remoteWakeCount > 0 ? Color.accentColor : Color.secondary)
                        }
                        .width(82)
                        TableColumn("Power State (On/Susp/Off)") { hp in
                            Text(hp.powerStateSummary ?? "—")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .width(min: 145, ideal: 175)
                        TableColumn("Health") { hp in
                            StatusBadge(
                                text: hp.totalErrorCount == 0 ? "Healthy" : "\(hp.totalErrorCount) Err",
                                color: hp.overcurrentCount > 0 ? .red : (hp.totalErrorCount > 0 ? .orange : .green)
                            )
                        }
                        .width(min: 76, ideal: 88)
                    }
                    .tableStyle(.inset(alternatesRowBackgrounds: true))
                    .frame(minHeight: 115, maxHeight: 175)
                }
            }
        }
    }

    private var builtInPortsSection: some View {
        InstrumentSection("All Built-In Ports Hardware Details", trailing: "\(monitor.snapshot.ports.count) detected") {
            Table(monitor.snapshot.ports) {
                TableColumn("Port") { p in
                    Text(p.name.replacingOccurrences(of: "Port-", with: ""))
                        .font(.system(.body, design: .monospaced))
                }
                .width(min: 110, ideal: 130)
                TableColumn("Type", value: \.portType)
                    .width(min: 70, ideal: 85)
                TableColumn("State") { p in
                    StatusBadge(text: p.active ? "Active" : "Idle", color: p.active ? .green : .secondary)
                }
                .width(min: 72, ideal: 84)
                TableColumn("Orientation") { p in
                    Text(p.plugOrientation ?? "—")
                        .font(.system(.caption, design: .monospaced))
                }
                .width(min: 100, ideal: 120)
                TableColumn("Auth / OC") { p in
                    let authStr = p.authenticationStatus ?? (p.portAuthenticated.map { $0 ? "Auth" : "—" } ?? "—")
                    let ocStr = p.overcurrentCount.map { $0 > 0 ? " · OC:\($0)" : "" } ?? ""
                    Text("\(authStr)\(ocStr)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle((p.overcurrentCount ?? 0) > 0 ? Color.red : Color.secondary)
                }
                .width(min: 75, ideal: 95)
                TableColumn("Transports Active") { p in
                    Text(p.transportsActive.isEmpty ? "—" : p.transportsActive.joined(separator: ", "))
                        .font(.caption)
                }
                TableColumn("Supported / DP") { p in
                    let sup = p.transportsSupported.isEmpty ? "—" : p.transportsSupported.joined(separator: ", ")
                    let dp = p.displayPortPinAssignment.map { " · DP:\($0)" } ?? ""
                    Text("\(sup)\(dp)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .frame(minHeight: 175)
        }
    }

    private var portControllerFaultsSection: some View {
        InstrumentSection(
            "Port Controller Fault Counters & Role Swaps (Boot-Cumulative)",
            trailing: monitor.sessionBaseline.map { b in
                let cur = monitor.snapshot.activePortController?.totalFaultCount ?? b.portFaultCount
                let delta = max(0, cur - b.portFaultCount)
                return "Current Session: \(delta) new fault(s)"
            } ?? "Since Last Reboot"
        ) {
            if monitor.snapshot.portControllers.isEmpty {
                Text("Not reported by this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("Explain:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ExplainedLabel("CapMismatch", term: .capMismatch, font: .caption)
                        ExplainedLabel("HardReset", term: .hardReset, font: .caption)
                        ExplainedLabel("ShortDetect", term: .shortDetect, font: .caption)
                        ExplainedLabel("I2C Err", term: .i2cErr, font: .caption)
                        ExplainedLabel("SRDO/SRDY", term: .srdoSrdy, font: .caption)
                        Spacer()
                    }
                    Text("These counters accumulate on each port since your Mac booted — prior faults from older docks or cables do not penalize a newly connected charger unless counts increase during this session.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Table(monitor.snapshot.portControllers) {
                        TableColumn("Port") { pc in
                            let live = monitor.snapshot.isPortControllerLive(pc.portIndex)
                            HStack(spacing: 4) {
                                Circle().fill(live ? Color.green : Color.clear).frame(width: 6, height: 6)
                                Text("Port #\(pc.portIndex + 1)").font(.system(.body, design: .monospaced))
                            }
                        }
                        .width(74)
                        TableColumn("Attaches") { pc in
                            Text("\(pc.attachCount)").font(.system(.body, design: .monospaced)).monospacedDigit()
                        }
                        .width(64)
                        TableColumn("Cap / Hard / Short") { pc in
                            let anyFault = pc.capMismatch + pc.hardResetCount + pc.shortDetectCount > 0
                            Text("\(pc.capMismatch) / \(pc.hardResetCount) / \(pc.shortDetectCount)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(anyFault ? Color.red : Color.secondary)
                        }
                        .width(min: 105, ideal: 118)
                        TableColumn("I2C / SRDO / SRDY") { pc in
                            let anyErr = pc.i2cErrCount + pc.srdoRejectCount + pc.srdyRejectCount > 0
                            Text("\(pc.i2cErrCount) / \(pc.srdoRejectCount) / \(pc.srdyRejectCount)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(anyErr ? Color.orange : Color.secondary)
                        }
                        .width(min: 105, ideal: 118)
                        TableColumn("Role Swaps (P/D)") { pc in
                            let fails = pc.pwrRoleSwapFailCount + pc.dataRoleSwapFailCount
                            Text("\(pc.pwrRoleSwapCount)/\(pc.dataRoleSwapCount)" + (fails > 0 ? " (!\(fails))" : ""))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(fails > 0 ? Color.orange : Color.secondary)
                        }
                        .width(min: 95, ideal: 110)
                        TableColumn("VDO / FET / HV Err") { pc in
                            let errs = pc.vdoFailCount + pc.inpFetEnFailCount + pc.hvEnRecoveryCount + pc.stuckCmdCount
                            Text("\(pc.vdoFailCount) / \(pc.inpFetEnFailCount) / \(pc.hvEnRecoveryCount)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(pc.inpFetEnFailCount > 0 ? Color.red : (errs > 0 ? Color.orange : Color.secondary))
                        }
                        .width(min: 105, ideal: 118)
                        TableColumn("Election / Loser") { pc in
                            let txt = (pc.electionFailReason == 0 && pc.loserReason == 0)
                                ? "OK (0/0)"
                                : String(format: "0x%X / 0x%X", pc.electionFailReason, pc.loserReason)
                            Text(txt)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle((pc.electionFailReason != 0 || pc.loserReason != 0) ? Color.orange : Color.secondary)
                        }
                        TableColumn("FW") { pc in
                            Text(String(format: "0x%X", pc.fwVersion)).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        .width(72)
                    }
                    .tableStyle(.inset(alternatesRowBackgrounds: true))
                    .frame(minHeight: 145)
                }
            }
        }
    }

    private func laneColor(_ role: String?) -> Color {
        guard let role, role != "Idle", role != "—", !role.isEmpty else { return .secondary }
        return .accentColor
    }
}
