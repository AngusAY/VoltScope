import ChargerCore
import SwiftUI

struct PDOCapabilitiesView: View {
    let monitor: PowerTelemetryMonitor
    @State private var selectedPortIndex: Int = 0
    @State private var selectedPdoID: String?
    @State private var showAddDeviceForm: Bool = false
    @State private var newDeviceName: String = ""
    @State private var newDeviceCategory: String = "Accessory"
    @State private var newDeviceVoltageV: Double = 5.0
    @State private var newDeviceWatts: Double = 10.0
    @State private var newDeviceRequiresPPS: Bool = false

    private var activeController: PortControllerSnapshot? {
        if selectedPortIndex < monitor.snapshot.portControllers.count {
            return monitor.snapshot.portControllers[selectedPortIndex]
        }
        return monitor.snapshot.activePortController
    }

    private var selectedCompatibility: [DeviceCompatibilityEntry] {
        guard let pc = activeController else { return monitor.deviceCompatibility }
        let isLive = monitor.snapshot.isPortControllerLive(pc.portIndex)
        let negotiatedW = isLive
            ? Double(monitor.snapshot.adapter?.watts ?? 0)
            : (pc.activeContractRdo?.operatingPowerW ?? pc.decodedPDOs.map(\.maxWatts).max() ?? 0)
        return DeviceCompatibilityMatrix.evaluate(
            pdos: pc.decodedPDOs,
            negotiatedWatts: negotiatedW,
            customDevices: monitor.customDevices
        )
    }

    private func portDisplayLabel(for pc: PortControllerSnapshot) -> String {
        let count = pc.decodedPDOs.count
        let liveTag = monitor.snapshot.isPortControllerLive(pc.portIndex) ? " ● LIVE" : ""
        let matchedPort = monitor.snapshot.ports.first { monitor.snapshot.portControllerIndex(for: $0) == pc.portIndex }
        let portHint = matchedPort.map { $0.name.replacingOccurrences(of: "Port-", with: "") } ?? "Port #\(pc.portIndex + 1)"
        return "\(portHint) (\(count))\(liveTag)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Port Controller Picker
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ExplainedLabel(L10n.tr("USB-PD Source Capabilities (32-Bit PDO / APDO & Active RDO)"), term: .pdo, font: .headline)
                        Spacer()
                        HStack(spacing: 10) {
                            ExplainedLabel("PPS", term: .pps, font: .caption)
                            ExplainedLabel("AVS", term: .avs, font: .caption)
                            ExplainedLabel("EPR", term: .epr, font: .caption)
                            ExplainedLabel(L10n.tr("Unconstrained"), term: .unconstrained, font: .caption)
                            ExplainedLabel("DRP", term: .drp, font: .caption)
                        }
                        .foregroundStyle(.secondary)
                    }
                    if !monitor.snapshot.portControllers.isEmpty {
                        Picker(L10n.tr("Port Controller"), selection: $selectedPortIndex) {
                            ForEach(monitor.snapshot.portControllers) { pc in
                                Text(portDisplayLabel(for: pc))
                                    .tag(pc.portIndex)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 680, alignment: .leading)
                    }
                }

            if let pc = activeController, !pc.decodedPDOs.isEmpty {
                let isLivePort = monitor.snapshot.isPortControllerLive(pc.portIndex)
                HStack(spacing: 8) {
                    StatusBadge(
                        text: isLivePort ? L10n.tr("Live Active Port") : L10n.tr("Last Cached Port Data (Currently Unplugged)"),
                        color: isLivePort ? .green : .secondary
                    )
                    if !isLivePort {
                        Text(L10n.tr("macOS retains the last charger's PDO table per port after unplugging."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                // Active RDO strip
                if let rdo = pc.activeContractRdo {
                    InstrumentReadoutStrip {
                        MetricCell(isLivePort ? L10n.tr("Active Contract RDO") : L10n.tr("Last Cached RDO"), value: rdo.rawHex, detail: L10n.tr("Object Position #%d", rdo.objectPosition), tint: isLivePort ? .accentColor : .secondary, helpTerm: .rdo)
                        Divider()
                        MetricCell(
                            L10n.tr("Operating Voltage"),
                            value: rdo.operatingVoltageV.map { String(format: "%.2f V", $0) } ?? "—"
                        )
                        Divider()
                        MetricCell(
                            L10n.tr("Operating Current"),
                            value: rdo.operatingCurrentA.map { String(format: "%.2f A", $0) } ?? "—",
                            detail: rdo.maxCurrentA.map { L10n.tr("Max %.2f A", $0) }
                        )
                        Divider()
                        MetricCell(
                            L10n.tr("Negotiated Power"),
                            value: rdo.operatingPowerW.map { String(format: "%.1f W", $0) } ?? "—",
                            detail: !isLivePort ? L10n.tr("Cached") : (rdo.capabilityMismatch ? L10n.tr("Capability Mismatch!") : L10n.tr("Contract Valid")),
                            tint: !isLivePort ? .secondary : (rdo.capabilityMismatch ? .red : .green)
                        )
                    }
                }

                // Native macOS Table of PDOs
                Table(pc.decodedPDOs, selection: $selectedPdoID) {
                    TableColumn("#") { pdo in
                        HStack(spacing: 4) {
                            Text("\(pdo.position)")
                                .font(.system(.body, design: .monospaced))
                                .monospacedDigit()
                            if pc.activeContractRdo?.objectPosition == pdo.position {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                                    .font(.caption)
                            }
                        }
                    }
                    .width(min: 36, ideal: 44, max: 56)

                    TableColumn(L10n.tr("Type")) { pdo in
                        Text(pdo.supplyType.rawValue)
                            .fontWeight(pdo.isProgrammable ? .semibold : .regular)
                            .foregroundStyle(pdo.isEPR ? Color.accentColor : .primary)
                    }
                    .width(min: 70, ideal: 88)

                    TableColumn(L10n.tr("Voltage")) { pdo in
                        Text(pdo.voltageLabel)
                            .font(.system(.body, design: .monospaced))
                            .monospacedDigit()
                    }
                    .width(min: 95, ideal: 115)

                    TableColumn(L10n.tr("Max Current")) { pdo in
                        Text(String(format: "%.2f A", pdo.maxCurrentA))
                            .font(.system(.body, design: .monospaced))
                            .monospacedDigit()
                    }
                    .width(min: 75, ideal: 90)

                    TableColumn(L10n.tr("Max Power")) { pdo in
                        Text(String(format: "%.1f W", pdo.maxWatts))
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .monospacedDigit()
                    }
                    .width(min: 75, ideal: 90)

                    TableColumn(L10n.tr("Flags / Range")) { pdo in
                        Text(flagsLabel(for: pdo))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    TableColumn(L10n.tr("Raw 32-Bit Hex")) { pdo in
                        Text(pdo.rawHex)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 96, ideal: 108)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
                .frame(minHeight: 190, maxHeight: 260)
                .contextMenu(forSelectionType: String.self) { ids in
                    if let id = ids.first, let pdo = pc.decodedPDOs.first(where: { $0.id == id }) {
                        Button(L10n.tr("Copy Raw Hex (%@)", pdo.rawHex)) {
                            AlertAndLaunchManager.shared.copyToClipboard(pdo.rawHex)
                            monitor.showToast(L10n.tr("Copied %@", pdo.rawHex))
                        }
                        Button(L10n.tr("Copy PDO Summary")) {
                            AlertAndLaunchManager.shared.copyToClipboard("#\(pdo.position) \(pdo.rawHex) — \(pdo.summary)")
                            monitor.showToast(L10n.tr("Copied PDO #%d summary", pdo.position))
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    L10n.tr("No USB-PD Capabilities Reported"),
                    systemImage: "bolt.slash",
                    description: Text(L10n.tr("Connect a USB-PD or MagSafe 3 charger to inspect advertised 32-bit PDO/APDO objects."))
                )
                .frame(height: 180)
            }

            // Device Compatibility Matrix (dynamically bound to the selected port controller + inline custom devices)
            InstrumentSection(
                L10n.tr("What Else Can This Port's Charger Power?"),
                trailing: L10n.tr("%d devices (%d custom)", selectedCompatibility.count, monitor.customDevices.count)
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Button(showAddDeviceForm ? L10n.tr("Hide Add Device") : L10n.tr("+ Add Custom Device")) {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showAddDeviceForm.toggle()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        if !monitor.customDevices.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(monitor.customDevices) { dev in
                                        HStack(spacing: 4) {
                                            Text("\(dev.name) (\(Int(dev.requiredVoltageV))V/\(Int(dev.requiredWatts))W)")
                                                .font(.system(.caption2, design: .monospaced))
                                            Button {
                                                monitor.deleteCustomDevice(id: dev.id)
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.plain)
                                            .help("Delete \(dev.name)")
                                        }
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Color(nsColor: .windowBackgroundColor))
                                        .clipShape(Capsule())
                                        .overlay(Capsule().stroke(Color(nsColor: .separatorColor), lineWidth: 0.5))
                                    }
                                }
                            }
                        } else {
                            Text("Add your own lights, cameras, phones, or monitors to check compatibility against any charger.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    if showAddDeviceForm {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Text("Quick Add:")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button("USB Desk Light (5V / 10W)") {
                                    monitor.addCustomDevice(CustomDeviceSpec(name: "USB Desk Light", category: "Accessory", requiredVoltageV: 5, requiredWatts: 10, requiresPPS: false))
                                }
                                Button("Mirrorless Camera (9V / 18W)") {
                                    monitor.addCustomDevice(CustomDeviceSpec(name: "Mirrorless Camera", category: "Camera", requiredVoltageV: 9, requiredWatts: 18, requiresPPS: false))
                                }
                                Button("Portable Monitor (20V / 30W)") {
                                    monitor.addCustomDevice(CustomDeviceSpec(name: "Portable Monitor", category: "Display", requiredVoltageV: 20, requiredWatts: 30, requiresPPS: false))
                                }
                                Spacer()
                            }
                            .controlSize(.mini)

                            HStack(spacing: 8) {
                                TextField("Device name (e.g. Key Light, Pixel 10)", text: $newDeviceName)
                                    .textFieldStyle(.roundedBorder)
                                Picker("Category", selection: $newDeviceCategory) {
                                    Text("Accessory").tag("Accessory")
                                    Text("Phone").tag("Phone")
                                    Text("Tablet").tag("Tablet")
                                    Text("Laptop").tag("Laptop")
                                    Text("Camera").tag("Camera")
                                    Text("Handheld").tag("Handheld")
                                    Text("Display").tag("Display")
                                }
                                .labelsHidden()
                                .frame(width: 105)

                                Picker("Voltage", selection: $newDeviceVoltageV) {
                                    Text("5 V").tag(5.0)
                                    Text("9 V").tag(9.0)
                                    Text("12 V").tag(12.0)
                                    Text("15 V").tag(15.0)
                                    Text("20 V").tag(20.0)
                                    Text("28 V EPR").tag(28.0)
                                }
                                .labelsHidden()
                                .frame(width: 92)

                                Stepper(value: $newDeviceWatts, in: 1...240, step: 5) {
                                    Text("\(Int(newDeviceWatts)) W")
                                        .font(.system(.caption, design: .monospaced))
                                        .monospacedDigit()
                                }
                                .frame(width: 92)

                                Toggle("PPS", isOn: $newDeviceRequiresPPS)
                                    .toggleStyle(.checkbox)

                                Button("Add") {
                                    monitor.addCustomDevice(CustomDeviceSpec(
                                        name: newDeviceName,
                                        category: newDeviceCategory,
                                        requiredVoltageV: newDeviceVoltageV,
                                        requiredWatts: newDeviceWatts,
                                        requiresPPS: newDeviceRequiresPPS
                                    ))
                                    newDeviceName = ""
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(newDeviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
                        )
                    }

                    Table(selectedCompatibility) {
                        TableColumn(L10n.tr("Device")) { item in
                            Text(item.deviceName).fontWeight(.medium)
                        }
                        .width(min: 170, ideal: 210)
                        TableColumn(L10n.tr("Category")) { item in
                            Text(item.localizedCategory)
                        }
                        .width(min: 70, ideal: 80)
                        TableColumn(L10n.tr("Required Profile")) { item in
                            Text(item.requiredProfile)
                                .font(.system(.caption, design: .monospaced))
                        }
                        .width(min: 150, ideal: 190)
                        TableColumn(L10n.tr("Verdict")) { item in
                            StatusBadge(text: item.localizedVerdict, color: verdictColor(item.verdict))
                        }
                        .width(min: 105, ideal: 118)
                        TableColumn(L10n.tr("Notes")) { item in
                            Text(item.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tableStyle(.inset(alternatesRowBackgrounds: true))
                    .frame(minHeight: 220)
                }
            }
            }
            .padding(16)
        }
        .onAppear {
            if let active = monitor.snapshot.activePortController {
                selectedPortIndex = active.portIndex
            }
        }
        .onChange(of: monitor.snapshot.activePortController?.portIndex) { _, newIdx in
            if let newIdx {
                selectedPortIndex = newIdx
            }
        }
    }

    private func flagsLabel(for pdo: DecodedPDO) -> String {
        if let sec = pdo.secondaryRangeDescription { return sec }
        var parts: [String] = []
        if pdo.unconstrainedPower { parts.append("Unconstrained") }
        if pdo.dualRolePower { parts.append("DRP") }
        if pdo.dualRoleData { parts.append("DRD") }
        if pdo.eprModeCapable { parts.append("EPR") }
        return parts.isEmpty ? "Standard" : parts.joined(separator: " · ")
    }

    private func verdictColor(_ verdict: String) -> Color {
        switch verdict {
        case "Fast Charge": return .green
        case "Standard": return .accentColor
        case "Slow / Trickle": return .orange
        default: return .red
        }
    }
}
