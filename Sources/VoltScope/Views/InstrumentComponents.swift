import ChargerCore
import SwiftUI

// MARK: - Native macOS Precision Instrument Primitives

/// Flat, hairline-bordered grouped surface with refined macOS elevation.
struct InstrumentSection<Content: View>: View {
    let title: String
    let trailing: String?
    let helpTerm: GlossaryTerm?
    @ViewBuilder let content: Content

    init(_ title: String, trailing: String? = nil, helpTerm: GlossaryTerm? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing
        self.helpTerm = helpTerm
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let term = helpTerm {
                    HelpPopoverButton(term: term)
                }
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.system(.caption, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            content
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.75)
                )
        }
    }
}

/// Hairline-divided horizontal readout cell (SF Pro caption + SF Mono tabular value).
struct MetricCell: View {
    let label: String
    let value: String
    let detail: String?
    let tint: Color
    let helpTerm: GlossaryTerm?

    init(_ label: String, value: String, detail: String? = nil, tint: Color = .primary, helpTerm: GlossaryTerm? = nil) {
        self.label = label
        self.value = value
        self.detail = detail
        self.tint = tint
        self.helpTerm = helpTerm
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let term = helpTerm {
                    HelpPopoverButton(term: term)
                }
            }
            Text(value)
                .font(.system(.title3, design: .monospaced).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(.system(.caption2, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// Flat hairline-bordered horizontal strip of MetricCells.
struct InstrumentReadoutStrip<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) {
            content
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
        )
    }
}

/// Semantic-only status badge (subtle neutral/semantic hairline pill).
struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(color.opacity(0.35), lineWidth: 0.5)
        )
    }
}

/// Flat precision arc gauge for 0-100 Charger Score.
struct ScoreArc: View {
    let score: Int
    let grade: ChargerGrade
    let connected: Bool
    var size: CGFloat = 68

    private var strokeColor: Color {
        guard connected else { return Color(nsColor: .tertiaryLabelColor) }
        switch grade {
        case .a: return .green
        case .b: return .accentColor
        case .c: return .orange
        case .d, .f: return .red
        }
    }

    var body: some View {
        let lw = max(4.5, size * 0.08)
        ZStack {
            Circle()
                .fill(connected ? strokeColor.opacity(0.06) : Color.clear)
            Circle()
                .trim(from: 0.15, to: 0.85)
                .stroke(Color(nsColor: .separatorColor).opacity(0.7), style: StrokeStyle(lineWidth: lw, lineCap: .round))
                .rotationEffect(.degrees(90))
            Circle()
                .trim(from: 0.15, to: 0.15 + (0.70 * Double(max(0, min(100, score))) / 100.0))
                .stroke(strokeColor, style: StrokeStyle(lineWidth: lw, lineCap: .round))
                .rotationEffect(.degrees(90))
                .animation(.easeInOut(duration: 0.35), value: score)
            VStack(spacing: 0) {
                Text(connected ? grade.rawValue : "—")
                    .font(.system(size: size * 0.32, weight: .bold, design: .monospaced))
                    .foregroundStyle(strokeColor)
                Text(connected ? "\(score)/100" : "BATT")
                    .font(.system(size: max(9, size * 0.145), design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Visual Energy Flow Schematic: Wall/Adapter -> DC-In -> System Load + Battery Pack.
struct PowerFlowSchematicView: View {
    let snapshot: ChargerSnapshot
    let cRate: Double

    var body: some View {
        let inW = snapshot.liveInputWatts
        let sysW = snapshot.liveSystemLoadWatts
        let batW = snapshot.liveBatteryWatts
        let plugged = snapshot.isExternalConnected
        let effLossW: Double? = {
            if let mw = snapshot.telemetry.adapterEfficiencyLossMw, mw > 0 { return Double(mw) / 1000.0 }
            let diff = inW - sysW - max(0, batW)
            return plugged && diff > 0.4 ? diff : nil
        }()

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                // Node 1: Source
                flowNode(
                    title: plugged ? (snapshot.adapter?.familyName ?? "External AC") : "Battery Only",
                    primaryValue: plugged ? String(format: "%.1f W", inW) : "0.0 W",
                    secondaryValue: plugged
                        ? String(
                            format: "%.2fV · %.2fA",
                            snapshot.liveVbusVolts ?? 0,
                            snapshot.liveIbusAmps ?? 0
                        )
                        : "Unplugged",
                    accent: plugged ? .green : .secondary
                ) {
                    if plugged {
                        Image(systemName: "powerplug.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else {
                        LiveBatteryIcon(
                            soc: snapshot.battery.socMacOS,
                            isExternalConnected: false,
                            isCharging: false,
                            useSemanticColor: true
                        )
                    }
                }

                // Directional Link 1
                flowArrow(active: plugged && inW > 0.5, tint: .green, label: plugged ? "DC-In" : "Off")

                // Node 2: Mac System Load
                flowNode(
                    title: "System Load",
                    primaryValue: String(format: "%.1f W", sysW),
                    secondaryValue: "Thermal: \(snapshot.thermalPressure.rawValue)",
                    accent: .accentColor
                ) {
                    Image(systemName: "cpu")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }

                // Directional Link 2
                flowArrow(
                    active: abs(batW) > 0.5,
                    tint: batW >= 0 ? .green : .orange,
                    label: batW > 0.5 ? "Charge" : (batW < -0.5 ? "Drain" : "Hold"),
                    reversed: batW < -0.5
                )

                // Node 3: Battery Pack
                flowNode(
                    title: "Battery (\(snapshot.battery.socMacOS)%)",
                    primaryValue: String(format: "%+.1f W", batW),
                    secondaryValue: String(format: "%+.2fC · %.0f%% Health", cRate, snapshot.battery.healthPercent),
                    accent: batW > 0.5 ? .green : (batW < -0.5 ? .orange : .secondary)
                ) {
                    LiveBatteryIcon(
                        soc: snapshot.battery.socMacOS,
                        isExternalConnected: plugged,
                        isCharging: snapshot.isCharging,
                        useSemanticColor: true
                    )
                }
            }

            SegmentedPowerBar(
                inputWatts: inW,
                systemWatts: sysW,
                batteryWatts: batW
            )

            if let loss = effLossW {
                HStack(spacing: 6) {
                    Image(systemName: "flame")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text(String(format: "Est. conversion / VRM loss: %.1f W", loss))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
    }

    private func flowNode<Icon: View>(
        title: String,
        primaryValue: String,
        secondaryValue: String,
        accent: Color,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                icon()
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(primaryValue)
                .font(.system(.title3, design: .monospaced).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(accent == .secondary ? .secondary : .primary)
                .lineLimit(1)
            Text(secondaryValue)
                .font(.system(.caption2, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(accent.opacity(0.32), lineWidth: 0.75)
        )
    }

    private func flowArrow(active: Bool, tint: Color, label: String, reversed: Bool = false) -> some View {
        VStack(spacing: 2) {
            Image(systemName: reversed ? "arrow.left" : "arrow.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(active ? tint : Color(nsColor: .tertiaryLabelColor))
            Text(label)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(active ? tint : .secondary)
        }
        .frame(width: 42)
    }
}

/// Floating confirmation toast pill for clipboard copy, export, and SMC actions.
struct ToastBanner: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial)
        .clipShape(Capsule())
        .overlay(
            Capsule().stroke(Color(nsColor: .separatorColor), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }
}

/// Exact 0-100% proportional battery gauge icon for in-app surfaces (Overview, Sidebar, Settings).
struct LiveBatteryIcon: View {
    let soc: Int
    let isExternalConnected: Bool
    let isCharging: Bool
    var useSemanticColor: Bool = false
    var width: CGFloat = 20
    var height: CGFloat = 10.5

    private var clampedFraction: CGFloat {
        CGFloat(min(100, max(0, soc))) / 100.0
    }

    private var fillColor: Color {
        guard useSemanticColor else { return .primary }
        if isExternalConnected && isCharging { return .green }
        if soc <= 15 { return .red }
        if soc <= 25 { return .orange }
        return isExternalConnected ? .green : .primary
    }

    var body: some View {
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2.2, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.85), lineWidth: 1)
                    .frame(width: width, height: height)

                let innerMax = max(1, width - 3.5)
                RoundedRectangle(cornerRadius: 1.0, style: .continuous)
                    .fill(fillColor)
                    .frame(width: max(clampedFraction > 0 ? 1.2 : 0, innerMax * clampedFraction), height: max(2, height - 3.5))
                    .padding(.leading, 1.75)

                if isExternalConnected {
                    Image(systemName: isCharging ? "bolt.fill" : "powerplug.fill")
                        .font(.system(size: max(6.5, height * 0.68), weight: .bold))
                        .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                        .shadow(color: .black.opacity(0.35), radius: 0.5)
                        .frame(width: width, height: height)
                }
            }

            RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                .fill(Color.secondary.opacity(0.85))
                .frame(width: 1.5, height: height * 0.42)
        }
        .accessibilityLabel("Battery \(soc) percent\(isCharging ? ", charging" : (isExternalConnected ? ", on AC power" : ""))")
    }
}

/// Dynamic battery SF Symbol matching current SoC and charging state.
func dynamicBatterySymbol(soc: Int, isExternalConnected: Bool, isCharging: Bool) -> String {
    if isExternalConnected && isCharging {
        return "bolt.fill"
    }
    if isExternalConnected {
        return "powerplug.fill"
    }
    switch soc {
    case 88...100: return "battery.100percent"
    case 63..<88: return "battery.75percent"
    case 38..<63: return "battery.50percent"
    case 15..<38: return "battery.25percent"
    default: return "battery.0percent"
    }
}

/// Proportional horizontal power-flow bar (System Load vs Battery Charge vs Loss).
struct SegmentedPowerBar: View {
    let inputWatts: Double
    let systemWatts: Double
    let batteryWatts: Double

    var body: some View {
        let total = max(1.0, max(inputWatts, systemWatts + max(0, batteryWatts)))
        let sysFrac = min(1.0, max(0, systemWatts / total))
        let batFrac = min(1.0 - sysFrac, max(0, max(0, batteryWatts) / total))

        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 1) {
                    Rectangle()
                        .fill(Color.accentColor)
                        .frame(width: geo.size.width * sysFrac)
                    if batFrac > 0.005 {
                        Rectangle()
                            .fill(Color.green)
                            .frame(width: geo.size.width * batFrac)
                    }
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor).opacity(0.6))
                }
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            }
            .frame(height: 8)

            HStack(spacing: 16) {
                legendDot(color: .accentColor, text: String(format: "System %.1f W", systemWatts))
                legendDot(
                    color: batteryWatts >= 0 ? .green : .red,
                    text: String(format: "Battery %+.1f W", batteryWatts)
                )
                legendDot(
                    color: Color(nsColor: .tertiaryLabelColor),
                    text: String(format: "Wall/DC-In %.1f W", inputWatts)
                )
                Spacer()
            }
            .font(.system(.caption, design: .monospaced))
            .monospacedDigit()
        }
    }

    private func legendDot(color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(text)
                .foregroundStyle(.secondary)
        }
    }
}

/// Proportional Apple Silicon subsystem power bar (CPU / GPU / ANE / DRAM / Display+Rest).
struct SubsystemPowerStripView: View {
    let breakdown: SubsystemPowerBreakdown
    let totalSystemWatts: Double

    private var restWatts: Double {
        max(0, totalSystemWatts - breakdown.totalSocWatts)
    }

    private var denom: Double {
        max(0.5, max(totalSystemWatts, breakdown.totalSocWatts))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Apple Silicon Subsystem Power (IOReport)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "SoC %.1f W / Sys %.1f W", breakdown.totalSocWatts, totalSystemWatts))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            GeometryReader { geo in
                HStack(spacing: 1) {
                    if breakdown.cpuWatts > 0.05 {
                        Rectangle()
                            .fill(Color.blue)
                            .frame(width: geo.size.width * CGFloat(breakdown.cpuWatts / denom))
                    }
                    if breakdown.gpuWatts > 0.05 {
                        Rectangle()
                            .fill(Color.purple)
                            .frame(width: geo.size.width * CGFloat(breakdown.gpuWatts / denom))
                    }
                    if breakdown.aneWatts > 0.05 {
                        Rectangle()
                            .fill(Color.pink)
                            .frame(width: geo.size.width * CGFloat(breakdown.aneWatts / denom))
                    }
                    if breakdown.dramWatts > 0.05 {
                        Rectangle()
                            .fill(Color.teal)
                            .frame(width: geo.size.width * CGFloat(breakdown.dramWatts / denom))
                    }
                    if breakdown.otherSocWatts > 0.05 {
                        Rectangle()
                            .fill(Color.orange.opacity(0.8))
                            .frame(width: geo.size.width * CGFloat(breakdown.otherSocWatts / denom))
                    }
                    if restWatts > 0.05 {
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor).opacity(0.65))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            }
            .frame(height: 7)

            HStack(spacing: 12) {
                chip(color: .blue, label: String(format: "CPU %.1f W", breakdown.cpuWatts))
                chip(color: .purple, label: String(format: "GPU %.1f W", breakdown.gpuWatts))
                if breakdown.aneWatts >= 0.05 {
                    chip(color: .pink, label: String(format: "ANE %.1f W", breakdown.aneWatts))
                }
                chip(color: .teal, label: String(format: "DRAM %.1f W", breakdown.dramWatts))
                if restWatts >= 0.2 {
                    chip(color: Color(nsColor: .tertiaryLabelColor), label: String(format: "Display/Rest %.1f W", restWatts))
                }
                Spacer()
            }
            .font(.system(.caption2, design: .monospaced))
            .monospacedDigit()
        }
    }

    private func chip(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .foregroundStyle(.secondary)
        }
    }
}

/// Compact key-value row with monospaced value and optional `?` plain-language popover.
struct KeyValueRow: View {
    let key: String
    let value: String
    let tint: Color
    let helpTerm: GlossaryTerm?

    init(_ key: String, _ value: String, tint: Color = .primary, helpTerm: GlossaryTerm? = nil) {
        self.key = key
        self.value = value
        self.tint = tint
        self.helpTerm = helpTerm
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(key)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let term = helpTerm {
                HelpPopoverButton(term: term)
            }
            Spacer(minLength: 12)
            Text(value)
                .font(.system(.subheadline, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(tint)
                .multilineTextAlignment(.trailing)
        }
    }
}

func severityColor(_ severity: String) -> Color {
    switch severity {
    case "ok": return .green
    case "warning": return .orange
    case "critical": return .red
    default: return .secondary
    }
}
