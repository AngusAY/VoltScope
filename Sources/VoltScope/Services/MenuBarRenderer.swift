import AppKit
import ChargerCore
import SwiftUI

/// Renders crisp Retina NSImages for macOS MenuBarExtra so proportional 0–100% battery gauges,
/// radial SoC dials, live wattage sparklines, and compact 2-line readouts look native on macOS.
enum MenuBarRenderer {
    static func renderIcon(
        style: MenuBarIconStyle,
        soc: Int,
        isExternalConnected: Bool,
        isCharging: Bool,
        colorMode: MenuBarColorMode,
        recentWatts: [Double] = []
    ) -> NSImage? {
        switch style {
        case .none, .sfSymbol:
            return nil
        case .boltOnly:
            return renderBoltOrPlug(isExternalConnected: isExternalConnected, isCharging: isCharging, colorMode: colorMode)
        case .batteryGauge:
            return renderBatteryGauge(
                soc: soc,
                isExternalConnected: isExternalConnected,
                isCharging: isCharging,
                showPercentInside: false,
                colorMode: colorMode
            )
        case .batteryPercentInside:
            return renderBatteryGauge(
                soc: soc,
                isExternalConnected: isExternalConnected,
                isCharging: isCharging,
                showPercentInside: true,
                colorMode: colorMode
            )
        case .radialRing:
            return renderRadialDial(
                soc: soc,
                isExternalConnected: isExternalConnected,
                isCharging: isCharging,
                colorMode: colorMode
            )
        case .powerSparkline:
            return renderPowerSparkline(
                samples: recentWatts,
                isExternalConnected: isExternalConnected,
                colorMode: colorMode
            )
        }
    }

    static func renderStackedText(
        topLine: String,
        bottomLine: String,
        monospaced: Bool,
        weight: MenuBarFontWeight,
        tint: NSColor?
    ) -> NSImage {
        let nsWeight = mapNSWeight(weight)
        let font = monospaced
            ? NSFont.monospacedDigitSystemFont(ofSize: 8.8, weight: nsWeight)
            : NSFont.systemFont(ofSize: 8.8, weight: nsWeight)
        let color = tint ?? NSColor.labelColor
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let topAttr = NSAttributedString(string: topLine, attributes: attrs)
        let botAttr = NSAttributedString(string: bottomLine, attributes: attrs)
        let topSize = topAttr.size()
        let botSize = botAttr.size()
        let width = ceil(max(topSize.width, botSize.width)) + 2
        let height: CGFloat = 18

        let img = NSImage(size: NSSize(width: max(12, width), height: height), flipped: false) { rect in
            let topOrigin = NSPoint(x: (rect.width - topSize.width) / 2.0, y: height / 2.0 - 0.5)
            let botOrigin = NSPoint(x: (rect.width - botSize.width) / 2.0, y: 0.5)
            topAttr.draw(at: topOrigin)
            botAttr.draw(at: botOrigin)
            return true
        }
        img.isTemplate = (tint == nil)
        return img
    }

    static func semanticNSColor(soc: Int, isExternalConnected: Bool, isCharging: Bool) -> NSColor? {
        if isExternalConnected && isCharging { return NSColor.systemGreen }
        if soc <= 15 { return NSColor.systemRed }
        if soc <= 20 { return NSColor.systemOrange }
        if isExternalConnected { return NSColor.systemGreen }
        return nil
    }

    static func semanticSwiftUIColor(soc: Int, isExternalConnected: Bool, isCharging: Bool, colorMode: MenuBarColorMode) -> Color {
        guard colorMode == .semantic else { return .primary }
        if isExternalConnected && isCharging { return .green }
        if soc <= 15 { return .red }
        if soc <= 20 { return .orange }
        if isExternalConnected { return .green }
        return .primary
    }

    static func mapNSWeight(_ weight: MenuBarFontWeight) -> NSFont.Weight {
        switch weight {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        }
    }

    static func mapSwiftUIWeight(_ weight: MenuBarFontWeight) -> Font.Weight {
        switch weight {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        }
    }

    // MARK: - Precision Battery Gauge & Pill-with-%

    private static func renderBatteryGauge(
        soc: Int,
        isExternalConnected: Bool,
        isCharging: Bool,
        showPercentInside: Bool,
        colorMode: MenuBarColorMode
    ) -> NSImage {
        let clampedSoc = min(100, max(0, soc))
        let fraction = CGFloat(clampedSoc) / 100.0
        let bodyWidth: CGFloat = showPercentInside ? 26.0 : 22.0
        let bodyHeight: CGFloat = showPercentInside ? 13.0 : 11.5
        let nubWidth: CGFloat = 1.6
        let trailingBoltSpace: CGFloat = (showPercentInside && isExternalConnected) ? 7.5 : 0.0
        let totalWidth = bodyWidth + nubWidth + 2.0 + trailingBoltSpace
        let totalHeight: CGFloat = 16.0

        let isTemplate = (colorMode == .monochrome)
        let strokeColor: NSColor = isTemplate ? .black : .labelColor
        let fillColor: NSColor = {
            if isTemplate { return .black }
            if isExternalConnected && isCharging { return .systemGreen }
            if clampedSoc <= 15 { return .systemRed }
            if clampedSoc <= 20 { return .systemOrange }
            if isExternalConnected { return .systemGreen }
            return .labelColor
        }()

        let img = NSImage(size: NSSize(width: totalWidth, height: totalHeight), flipped: false) { _ in
            let bodyY = (totalHeight - bodyHeight) / 2.0
            let bodyRect = NSRect(x: 0.75, y: bodyY, width: bodyWidth, height: bodyHeight)
            let outline = NSBezierPath(roundedRect: bodyRect, xRadius: 2.6, yRadius: 2.6)
            outline.lineWidth = 1.15
            strokeColor.withAlphaComponent(isTemplate ? 0.92 : 0.85).setStroke()
            outline.stroke()

            // Terminal nub on the right
            let nubHeight: CGFloat = bodyHeight * 0.42
            let nubRect = NSRect(
                x: bodyRect.maxX + 0.8,
                y: bodyRect.midY - nubHeight / 2.0,
                width: nubWidth,
                height: nubHeight
            )
            let nubPath = NSBezierPath(roundedRect: nubRect, xRadius: 0.7, yRadius: 0.7)
            strokeColor.withAlphaComponent(isTemplate ? 0.85 : 0.78).setFill()
            nubPath.fill()

            // Proportional 0–100% fill inside the battery body
            let inset: CGFloat = 2.0
            let maxFillW = bodyWidth - inset * 2.0
            let fillW = fraction > 0 ? max(1.4, maxFillW * fraction) : 0
            if fillW > 0 {
                let fillRect = NSRect(
                    x: bodyRect.minX + inset,
                    y: bodyRect.minY + inset,
                    width: fillW,
                    height: bodyHeight - inset * 2.0
                )
                let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: 1.2, yRadius: 1.2)
                if showPercentInside {
                    fillColor.withAlphaComponent(isTemplate ? 0.28 : 0.36).setFill()
                } else {
                    fillColor.setFill()
                }
                fillPath.fill()
            }

            if showPercentInside {
                let label = "\(clampedSoc)"
                let font = NSFont.monospacedDigitSystemFont(ofSize: clampedSoc == 100 ? 7.8 : 8.6, weight: .bold)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: isTemplate ? NSColor.black : NSColor.labelColor
                ]
                let str = NSAttributedString(string: label, attributes: attrs)
                let sz = str.size()
                str.draw(at: NSPoint(x: bodyRect.midX - sz.width / 2.0, y: bodyRect.midY - sz.height / 2.0 - 0.3))

                // Draw crisp side charging bolt (or AC hold dot) next to the terminal nub when plugged in
                if isExternalConnected {
                    let bx = nubRect.maxX + 4.2
                    let by = bodyRect.midY
                    let badge = NSBezierPath()
                    if isCharging {
                        badge.move(to: NSPoint(x: bx + 0.6, y: by + 4.4))
                        badge.line(to: NSPoint(x: bx - 2.6, y: by - 0.3))
                        badge.line(to: NSPoint(x: bx - 0.2, y: by - 0.3))
                        badge.line(to: NSPoint(x: bx - 0.8, y: by - 4.4))
                        badge.line(to: NSPoint(x: bx + 2.6, y: by + 0.3))
                        badge.line(to: NSPoint(x: bx + 0.2, y: by + 0.3))
                        badge.close()
                    } else {
                        badge.appendOval(in: NSRect(x: bx - 2.0, y: by - 2.0, width: 4.0, height: 4.0))
                    }
                    (isTemplate ? NSColor.black : NSColor.systemGreen).setFill()
                    badge.fill()
                }
            } else if isExternalConnected {
                // Draw crisp charging bolt (or AC hold dot) centered over the battery body
                let cx = bodyRect.midX
                let cy = bodyRect.midY
                let bolt = NSBezierPath()
                if isCharging {
                    bolt.move(to: NSPoint(x: cx + 0.8, y: cy + 4.3))
                    bolt.line(to: NSPoint(x: cx - 2.9, y: cy - 0.3))
                    bolt.line(to: NSPoint(x: cx - 0.2, y: cy - 0.3))
                    bolt.line(to: NSPoint(x: cx - 0.9, y: cy - 4.3))
                    bolt.line(to: NSPoint(x: cx + 2.9, y: cy + 0.3))
                    bolt.line(to: NSPoint(x: cx + 0.2, y: cy + 0.3))
                    bolt.close()
                } else {
                    bolt.appendOval(in: NSRect(x: cx - 2.0, y: cy - 2.0, width: 4.0, height: 4.0))
                }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .clear
                bolt.lineWidth = 2.0
                NSColor.clear.setStroke()
                bolt.stroke()
                NSGraphicsContext.restoreGraphicsState()

                (isTemplate ? NSColor.black : NSColor.labelColor).setFill()
                bolt.fill()
            }
            return true
        }

        img.isTemplate = isTemplate
        return img
    }

    // MARK: - Radial SoC Precision Dial

    private static func renderRadialDial(
        soc: Int,
        isExternalConnected: Bool,
        isCharging: Bool,
        colorMode: MenuBarColorMode
    ) -> NSImage {
        let clampedSoc = min(100, max(0, soc))
        let fraction = CGFloat(clampedSoc) / 100.0
        let size: CGFloat = 16.0
        let isTemplate = (colorMode == .monochrome)
        let strokeColor: NSColor = {
            if isTemplate { return .black }
            if isExternalConnected && isCharging { return .systemGreen }
            if clampedSoc <= 15 { return .systemRed }
            if clampedSoc <= 20 { return .systemOrange }
            if isExternalConnected { return .systemGreen }
            return .labelColor
        }()

        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let center = NSPoint(x: size / 2.0, y: size / 2.0)
            let radius: CGFloat = 6.0

            // Subtle background track
            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = 1.9
            (isTemplate ? NSColor.black : NSColor.labelColor).withAlphaComponent(0.22).setStroke()
            track.stroke()

            // Exact clockwise progress arc from 12 o'clock (90°)
            if fraction > 0.01 {
                let arc = NSBezierPath()
                arc.appendArc(
                    withCenter: center,
                    radius: radius,
                    startAngle: 90,
                    endAngle: 90 - 360 * fraction,
                    clockwise: true
                )
                arc.lineWidth = 2.0
                arc.lineCapStyle = .round
                strokeColor.setStroke()
                arc.stroke()
            }

            // Center charging bolt or AC dot
            if isExternalConnected {
                let badge = NSBezierPath()
                if isCharging {
                    badge.move(to: NSPoint(x: center.x + 0.5, y: center.y + 3.2))
                    badge.line(to: NSPoint(x: center.x - 2.0, y: center.y - 0.2))
                    badge.line(to: NSPoint(x: center.x - 0.1, y: center.y - 0.2))
                    badge.line(to: NSPoint(x: center.x - 0.6, y: center.y - 3.2))
                    badge.line(to: NSPoint(x: center.x + 2.0, y: center.y + 0.2))
                    badge.line(to: NSPoint(x: center.x + 0.1, y: center.y + 0.2))
                    badge.close()
                } else {
                    badge.appendOval(in: NSRect(x: center.x - 1.6, y: center.y - 1.6, width: 3.2, height: 3.2))
                }
                strokeColor.setFill()
                badge.fill()
            }
            return true
        }
        img.isTemplate = isTemplate
        return img
    }

    // MARK: - Live Power Oscilloscope Sparkline

    private static func renderPowerSparkline(
        samples: [Double],
        isExternalConnected: Bool,
        colorMode: MenuBarColorMode
    ) -> NSImage {
        let width: CGFloat = 30.0
        let height: CGFloat = 15.0
        let isTemplate = (colorMode == .monochrome)
        let lineColor: NSColor = {
            if isTemplate { return .black }
            return isExternalConnected ? .systemGreen : .systemOrange
        }()

        let img = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            let insetX: CGFloat = 1.5
            let insetY: CGFloat = 2.0
            let plotW = width - insetX * 2.0
            let plotH = height - insetY * 2.0

            // Subtle hairline reticle frame bottom
            let baseline = NSBezierPath()
            baseline.move(to: NSPoint(x: insetX, y: insetY))
            baseline.line(to: NSPoint(x: width - insetX, y: insetY))
            baseline.lineWidth = 0.6
            (isTemplate ? NSColor.black : NSColor.labelColor).withAlphaComponent(0.25).setStroke()
            baseline.stroke()

            let pts = samples.suffix(20).map { max(0.0, $0) }
            guard !pts.isEmpty else { return true }
            let maxVal = max(10.0, pts.max() ?? 10.0)

            let trace = NSBezierPath()
            let count = max(1, pts.count)
            var lastPoint = NSPoint(x: insetX, y: insetY)
            for (idx, val) in pts.enumerated() {
                let x = count == 1 ? (insetX + plotW) : (insetX + plotW * CGFloat(idx) / CGFloat(count - 1))
                let y = insetY + plotH * CGFloat(min(1.0, val / maxVal))
                let p = NSPoint(x: x, y: y)
                if idx == 0 {
                    trace.move(to: p)
                } else {
                    trace.line(to: p)
                }
                lastPoint = p
            }
            if count == 1 {
                trace.move(to: NSPoint(x: insetX, y: lastPoint.y))
                trace.line(to: lastPoint)
            }
            trace.lineWidth = 1.35
            trace.lineJoinStyle = .round
            trace.lineCapStyle = .round
            lineColor.setStroke()
            trace.stroke()

            // Live terminal phosphor dot
            let dot = NSBezierPath(ovalIn: NSRect(x: lastPoint.x - 1.5, y: lastPoint.y - 1.5, width: 3.0, height: 3.0))
            lineColor.setFill()
            dot.fill()
            return true
        }
        img.isTemplate = isTemplate
        return img
    }

    private static func renderBoltOrPlug(
        isExternalConnected: Bool,
        isCharging: Bool,
        colorMode: MenuBarColorMode
    ) -> NSImage? {
        let name = isExternalConnected ? (isCharging ? "bolt.fill" : "powerplug.fill") : "bolt.slash"
        let base = NSImage(systemSymbolName: name, accessibilityDescription: "Power")
        if colorMode == .semantic, let base {
            let color: NSColor = isExternalConnected ? .systemGreen : .secondaryLabelColor
            let cfg = NSImage.SymbolConfiguration(paletteColors: [color])
            return base.withSymbolConfiguration(cfg)
        }
        base?.isTemplate = true
        return base
    }
}

/// Reusable SwiftUI view rendering the exact configured menu bar status item (used in MenuBarExtra and Settings live previews).
struct MenuBarStatusView: View {
    let config: MenuBarConfig
    let snapshot: ChargerSnapshot
    let score: ChargerScoreReport
    let intelligence: ChargingIntelligenceReport
    let powerPolicy: SystemPowerPolicy
    let peakTempC: Double?
    var fans: [SMCFanReading] = []
    var recentWatts: [Double] = []
    var profileOverride: MenuBarStatusProfile? = nil

    var body: some View {
        let profile = profileOverride ?? config.activeProfile(isExternalConnected: snapshot.isExternalConnected)
        let tokens = config.formattedTokens(
            snapshot: snapshot,
            score: score,
            intelligence: intelligence,
            powerPolicy: powerPolicy,
            peakTempC: peakTempC,
            fans: fans,
            profileOverride: profile
        )
        let textColor = MenuBarRenderer.semanticSwiftUIColor(
            soc: snapshot.battery.socMacOS,
            isExternalConnected: snapshot.isExternalConnected,
            isCharging: snapshot.isCharging,
            colorMode: profile.colorMode
        )

        HStack(spacing: 4) {
            if profile.iconPosition == .leading {
                iconView(profile: profile)
            }

            if !tokens.isEmpty {
                textView(tokens: tokens, profile: profile, textColor: textColor)
            }

            if profile.iconPosition == .trailing {
                iconView(profile: profile)
            }
        }
    }

    @ViewBuilder
    private func textView(tokens: [String], profile: MenuBarStatusProfile, textColor: Color) -> some View {
        if profile.layoutStyle == .stacked && tokens.count >= 2 {
            let top = tokens[0]
            let bottom = tokens.dropFirst().joined(separator: profile.separator.delimiter)
            let nsTint: NSColor? = profile.colorMode == .semantic
                ? MenuBarRenderer.semanticNSColor(
                    soc: snapshot.battery.socMacOS,
                    isExternalConnected: snapshot.isExternalConnected,
                    isCharging: snapshot.isCharging
                )
                : nil
            let stackedImg = MenuBarRenderer.renderStackedText(
                topLine: top,
                bottomLine: bottom,
                monospaced: profile.monospacedFont,
                weight: profile.fontWeight,
                tint: nsTint
            )
            Image(nsImage: stackedImg)
        } else {
            let joined = tokens.joined(separator: profile.separator.delimiter)
            let design: Font.Design = profile.monospacedFont ? .monospaced : .default
            Text(joined)
                .font(.system(size: profile.fontSize.pointSize, weight: MenuBarRenderer.mapSwiftUIWeight(profile.fontWeight), design: design))
                .monospacedDigit()
                .foregroundStyle(textColor)
        }
    }

    @ViewBuilder
    private func iconView(profile: MenuBarStatusProfile) -> some View {
        switch profile.iconStyle {
        case .none:
            EmptyView()
        case .sfSymbol:
            let symbol = dynamicBatterySymbol(
                soc: snapshot.battery.socMacOS,
                isExternalConnected: snapshot.isExternalConnected,
                isCharging: snapshot.isCharging
            )
            Image(systemName: symbol)
                .foregroundStyle(
                    MenuBarRenderer.semanticSwiftUIColor(
                        soc: snapshot.battery.socMacOS,
                        isExternalConnected: snapshot.isExternalConnected,
                        isCharging: snapshot.isCharging,
                        colorMode: profile.colorMode
                    )
                )
        case .batteryGauge, .batteryPercentInside, .radialRing, .powerSparkline, .boltOnly:
            if let img = MenuBarRenderer.renderIcon(
                style: profile.iconStyle,
                soc: snapshot.battery.socMacOS,
                isExternalConnected: snapshot.isExternalConnected,
                isCharging: snapshot.isCharging,
                colorMode: profile.colorMode,
                recentWatts: recentWatts
            ) {
                Image(nsImage: img)
            }
        }
    }
}
