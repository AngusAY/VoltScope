#!/usr/bin/env bash
set -euo pipefail

# Build a styled drag-and-drop macOS DMG installer for VoltScope.
# Usage: ./scripts/build-dmg.sh <app_path> <output_dmg> <version>

APP_PATH="${1:?Usage: build-dmg.sh <app_path> <output_dmg> <version>}"
OUTPUT_DMG="${2:?Usage: build-dmg.sh <app_path> <output_dmg> <version>}"
APP_VERSION="${3:-1.0.0}"

VOLUME_NAME="VoltScope ${APP_VERSION}"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/voltscope-dmg.XXXXXX")"
STAGE_DIR="$WORK_DIR/stage"
RW_DMG="$WORK_DIR/rw.dmg"
MOUNT_DIR=""

cleanup() {
    if [[ -n "$MOUNT_DIR" && -d "$MOUNT_DIR" ]]; then
        hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null || hdiutil detach "$MOUNT_DIR" -force -quiet 2>/dev/null || true
    fi
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p "$STAGE_DIR/.background"

echo "==> Rendering HiDPI multi-representation DMG installer background (660x400 pt, 1x + 2x TIFF)..."
BG_1X="$WORK_DIR/background.png"
BG_2X="$WORK_DIR/background@2x.png"
BG_TIFF="$STAGE_DIR/.background/background.tiff"
swift - "$BG_1X" "$BG_2X" "$APP_VERSION" << 'SWIFT_BG'
import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

let out1x = CommandLine.arguments[1]
let out2x = CommandLine.arguments[2]
let version = CommandLine.arguments[3]

let w: CGFloat = 660
let h: CGFloat = 400

func renderBackground(scale: CGFloat, to outPath: String) {
    let pxW = Int(w * scale)
    let pxH = Int(h * scale)

    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pxW,
        pixelsHigh: pxH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: w, height: h)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    ctx.shouldAntialias = true
    ctx.imageInterpolation = .high
    NSGraphicsContext.current = ctx

    let cg = ctx.cgContext
    cg.scaleBy(x: scale, y: scale)

    // AppKit origin is bottom-left; Finder icon coords have y=0 at top of the 400pt content area.
    // Finder places icons at (175, 205) and (485, 205) -> AppKit y = 400 - 205 = 195.
    // Shift the well center slightly lower (y = 186) so both the 104pt icon and its label sit inside the well.

    // 1. Clean light anodized-silver vertical gradient
    let bgGrad = NSGradient(
        starting: NSColor(calibratedRed: 0.965, green: 0.970, blue: 0.978, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.918, green: 0.928, blue: 0.942, alpha: 1.0)
    )!
    bgGrad.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: -90)

    // Subtle top accent hairline
    NSColor(calibratedRed: 0.20, green: 0.72, blue: 0.34, alpha: 0.85).setFill()
    NSRect(x: 0, y: h - 3, width: w, height: 3).fill()

    // 2. Header title & instruction
    let titlePara = NSMutableParagraphStyle()
    titlePara.alignment = .center

    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 21, weight: .semibold),
        .foregroundColor: NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.17, alpha: 1.0),
        .paragraphStyle: titlePara,
        .kern: -0.35
    ]
    NSAttributedString(string: "Install VoltScope", attributes: titleAttrs)
        .draw(in: NSRect(x: 0, y: h - 58, width: w, height: 28))

    let subAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .regular),
        .foregroundColor: NSColor(calibratedRed: 0.38, green: 0.42, blue: 0.48, alpha: 1.0),
        .paragraphStyle: titlePara
    ]
    NSAttributedString(string: "Drag VoltScope into the Applications folder", attributes: subAttrs)
        .draw(in: NSRect(x: 0, y: h - 82, width: w, height: 20))

    // 3. Soft icon wells around left (175, 186) and right (485, 186)
    let wellW: CGFloat = 164
    let wellH: CGFloat = 168
    let wellCenterY: CGFloat = 186

    let leftWell = NSRect(x: 175 - wellW / 2, y: wellCenterY - wellH / 2, width: wellW, height: wellH)
    let leftPath = NSBezierPath(roundedRect: leftWell, xRadius: 20, yRadius: 20)
    NSColor(calibratedWhite: 1.0, alpha: 0.74).setFill()
    leftPath.fill()
    NSColor(calibratedRed: 0.80, green: 0.83, blue: 0.87, alpha: 0.9).setStroke()
    leftPath.lineWidth = 1.0
    leftPath.stroke()

    let rightWell = NSRect(x: 485 - wellW / 2, y: wellCenterY - wellH / 2, width: wellW, height: wellH)
    let rightPath = NSBezierPath(roundedRect: rightWell, xRadius: 20, yRadius: 20)
    NSColor(calibratedWhite: 1.0, alpha: 0.50).setFill()
    rightPath.fill()
    NSColor(calibratedRed: 0.65, green: 0.70, blue: 0.77, alpha: 0.95).setStroke()
    rightPath.lineWidth = 1.5
    let dash: [CGFloat] = [6, 5]
    rightPath.setLineDash(dash, count: 2, phase: 0)
    rightPath.stroke()

    // 4. Clean centered drag arrow between wells
    let arrowY: CGFloat = 196
    let arrowStartX: CGFloat = 296
    let arrowEndX: CGFloat = 364

    let arrowShaft = NSBezierPath()
    arrowShaft.move(to: NSPoint(x: arrowStartX, y: arrowY))
    arrowShaft.line(to: NSPoint(x: arrowEndX - 2, y: arrowY))
    arrowShaft.lineWidth = 2.5
    arrowShaft.lineCapStyle = .round
    NSColor(calibratedRed: 0.20, green: 0.68, blue: 0.34, alpha: 0.92).setStroke()
    arrowShaft.stroke()

    let arrowHead = NSBezierPath()
    arrowHead.move(to: NSPoint(x: arrowEndX - 10, y: arrowY + 8))
    arrowHead.line(to: NSPoint(x: arrowEndX, y: arrowY))
    arrowHead.line(to: NSPoint(x: arrowEndX - 10, y: arrowY - 8))
    arrowHead.lineWidth = 2.5
    arrowHead.lineCapStyle = .round
    arrowHead.lineJoinStyle = .round
    NSColor(calibratedRed: 0.20, green: 0.68, blue: 0.34, alpha: 0.92).setStroke()
    arrowHead.stroke()

    // 5. Subtle footer metadata line (leaving room for Finder's optional bottom path bar)
    let footLine = NSBezierPath()
    footLine.move(to: NSPoint(x: 44, y: 66))
    footLine.line(to: NSPoint(x: w - 44, y: 66))
    NSColor(calibratedRed: 0.80, green: 0.83, blue: 0.87, alpha: 0.75).setStroke()
    footLine.lineWidth = 0.75
    footLine.stroke()

    let footAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
        .foregroundColor: NSColor(calibratedRed: 0.45, green: 0.49, blue: 0.56, alpha: 1.0),
        .paragraphStyle: titlePara
    ]
    NSAttributedString(
        string: "VoltScope v\(version) · macOS 14+ · voltscope.angusay.org",
        attributes: footAttrs
    ).draw(in: NSRect(x: 0, y: 38, width: w, height: 18))

    NSGraphicsContext.restoreGraphicsState()

    guard let cgImage = rep.cgImage,
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fputs("Failed to create PNG destination\n", stderr)
        exit(1)
    }
    let dpi = Double(72.0 * scale)
    let props: [CFString: Any] = [
        kCGImagePropertyDPIWidth: dpi,
        kCGImagePropertyDPIHeight: dpi
    ]
    CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        fputs("Failed to write PNG\n", stderr)
        exit(1)
    }
}

renderBackground(scale: 1.0, to: out1x)
renderBackground(scale: 2.0, to: out2x)
SWIFT_BG

tiffutil -cathidpicheck "$BG_1X" "$BG_2X" -out "$BG_TIFF" >/dev/null
rm -f "$BG_1X" "$BG_2X"

cp -R "$APP_PATH" "$STAGE_DIR/VoltScope.app"
ln -s /Applications "$STAGE_DIR/Applications"

if [[ -f "$APP_PATH/Contents/Resources/AppIcon.icns" ]]; then
    cp "$APP_PATH/Contents/Resources/AppIcon.icns" "$STAGE_DIR/.VolumeIcon.icns"
fi

# Calculate image size with generous headroom for .DS_Store & Finder metadata
APP_KB="$(du -sk "$STAGE_DIR" | awk '{print $1}')"
SIZE_MB="$(( (APP_KB / 1024) + 32 ))"

echo "==> Creating read-write DMG (${SIZE_MB}MB) for Finder layout..."
hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDRW \
    -size "${SIZE_MB}m" \
    "$RW_DMG" >/dev/null

ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
MOUNT_DIR="$(echo "$ATTACH_OUT" | awk -F'\t' '/\/Volumes\// {print $NF; exit}')"

if [[ -z "$MOUNT_DIR" || ! -d "$MOUNT_DIR" ]]; then
    echo "Failed to mount temporary DMG." >&2
    exit 1
fi

# Set custom volume icon before Finder layout (keep .background readable by Finder until after layout)
if command -v SetFile >/dev/null 2>&1; then
    SetFile -a C "$MOUNT_DIR" 2>/dev/null || true
    SetFile -a V "$MOUNT_DIR/.VolumeIcon.icns" 2>/dev/null || true
fi

# Apply Finder window layout (icon view, 660x400, Retina background, centered drag-and-drop positions)
echo "==> Applying Finder DMG layout..."
if ! osascript << APPLESCRIPT
tell application "Finder"
    tell disk "$VOLUME_NAME"
        open
        delay 1
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 140, 860, 568}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 104
        set text size of viewOptions to 13
        set background picture of viewOptions to (POSIX file "$MOUNT_DIR/.background/background.tiff" as alias)
        set position of item "VoltScope.app" of container window to {175, 205}
        set position of item "Applications" of container window to {485, 205}
        close
        open
        update without registering applications
        delay 2
        close
    end tell
end tell
APPLESCRIPT
then
    echo "Warning: Finder AppleScript layout skipped (headless/restricted session); DMG still contains background & Applications link." >&2
fi

if command -v SetFile >/dev/null 2>&1; then
    SetFile -a V "$MOUNT_DIR/.background" 2>/dev/null || true
fi

sync
hdiutil detach "$MOUNT_DIR" -quiet
MOUNT_DIR=""

echo "==> Compressing final DMG: $OUTPUT_DMG"
rm -f "$OUTPUT_DMG"
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$OUTPUT_DMG" >/dev/null

echo "==> Styled DMG ready: $OUTPUT_DMG"
