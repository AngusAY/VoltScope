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

echo "==> Rendering Retina DMG installer background (660x400 @1x/@2x)..."
swift - "$WORK_DIR/bg_1x.png" "$WORK_DIR/bg_2x.png" "$APP_VERSION" << 'SWIFT_BG'
import AppKit
import Foundation

let out1x = CommandLine.arguments[1]
let out2x = CommandLine.arguments[2]
let version = CommandLine.arguments[3]

func renderBackground(scale: CGFloat, to path: String) throws {
    let w: CGFloat = 660
    let h: CGFloat = 400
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

    // Note: AppKit coordinate system has origin (0,0) at bottom-left, while Finder icon coords have y=0 at top.
    // Window size: 660 x 400. Finder icon centers: (175, 210) and (485, 210) -> AppKit y = 400 - 210 = 190.

    // 1. Clean light anodized-silver vertical gradient (crisp contrast for Finder's icon labels)
    let bgGrad = NSGradient(
        starting: NSColor(calibratedRed: 0.965, green: 0.970, blue: 0.978, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.915, green: 0.925, blue: 0.940, alpha: 1.0)
    )!
    bgGrad.draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: -90)

    // Subtle top accent hairline
    NSColor(calibratedRed: 0.20, green: 0.72, blue: 0.34, alpha: 0.85).setFill()
    NSRect(x: 0, y: h - 3, width: w, height: 3).fill()

    // 2. Header title & instruction (top area)
    let titlePara = NSMutableParagraphStyle()
    titlePara.alignment = .center

    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
        .foregroundColor: NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.17, alpha: 1.0),
        .paragraphStyle: titlePara,
        .kern: -0.4
    ]
    let titleStr = NSAttributedString(string: "Install VoltScope", attributes: titleAttrs)
    titleStr.draw(in: NSRect(x: 0, y: h - 66, width: w, height: 30))

    let subAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .regular),
        .foregroundColor: NSColor(calibratedRed: 0.38, green: 0.42, blue: 0.48, alpha: 1.0),
        .paragraphStyle: titlePara
    ]
    let subStr = NSAttributedString(string: "Drag VoltScope into the Applications folder", attributes: subAttrs)
    subStr.draw(in: NSRect(x: 0, y: h - 90, width: w, height: 22))

    // 3. Soft icon wells around left (175, 190) and right (485, 190)
    let leftWell = NSRect(x: 175 - 78, y: 190 - 78, width: 156, height: 156)
    let leftPath = NSBezierPath(roundedRect: leftWell, xRadius: 22, yRadius: 22)
    NSColor(calibratedWhite: 1.0, alpha: 0.72).setFill()
    leftPath.fill()
    NSColor(calibratedRed: 0.80, green: 0.83, blue: 0.87, alpha: 0.9).setStroke()
    leftPath.lineWidth = 1.0
    leftPath.stroke()

    let rightWell = NSRect(x: 485 - 78, y: 190 - 78, width: 156, height: 156)
    let rightPath = NSBezierPath(roundedRect: rightWell, xRadius: 22, yRadius: 22)
    NSColor(calibratedWhite: 1.0, alpha: 0.50).setFill()
    rightPath.fill()
    NSColor(calibratedRed: 0.65, green: 0.70, blue: 0.77, alpha: 0.95).setStroke()
    rightPath.lineWidth = 1.5
    let dash: [CGFloat] = [6, 5]
    rightPath.setLineDash(dash, count: 2, phase: 0)
    rightPath.stroke()

    // 4. Clean centered drag arrow between wells (y = 198, slightly above label area)
    let arrowY: CGFloat = 198
    let arrowStartX: CGFloat = 294
    let arrowEndX: CGFloat = 366

    let arrowShaft = NSBezierPath()
    arrowShaft.move(to: NSPoint(x: arrowStartX, y: arrowY))
    arrowShaft.line(to: NSPoint(x: arrowEndX - 2, y: arrowY))
    arrowShaft.lineWidth = 2.6
    arrowShaft.lineCapStyle = .round
    NSColor(calibratedRed: 0.20, green: 0.68, blue: 0.34, alpha: 0.92).setStroke()
    arrowShaft.stroke()

    let arrowHead = NSBezierPath()
    arrowHead.move(to: NSPoint(x: arrowEndX - 11, y: arrowY + 9))
    arrowHead.line(to: NSPoint(x: arrowEndX, y: arrowY))
    arrowHead.line(to: NSPoint(x: arrowEndX - 11, y: arrowY - 9))
    arrowHead.lineWidth = 2.6
    arrowHead.lineCapStyle = .round
    arrowHead.lineJoinStyle = .round
    NSColor(calibratedRed: 0.20, green: 0.68, blue: 0.34, alpha: 0.92).setStroke()
    arrowHead.stroke()

    // 5. Subtle footer metadata line
    let footLine = NSBezierPath()
    footLine.move(to: NSPoint(x: 44, y: 46))
    footLine.line(to: NSPoint(x: w - 44, y: 46))
    NSColor(calibratedRed: 0.80, green: 0.83, blue: 0.87, alpha: 0.75).setStroke()
    footLine.lineWidth = 0.75
    footLine.stroke()

    let footAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
        .foregroundColor: NSColor(calibratedRed: 0.45, green: 0.49, blue: 0.56, alpha: 1.0),
        .paragraphStyle: titlePara
    ]
    let footStr = NSAttributedString(
        string: "VoltScope v\(version) · macOS 14+ · voltscope.angusay.org",
        attributes: footAttrs
    )
    footStr.draw(in: NSRect(x: 0, y: 18, width: w, height: 18))

    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: path))
    }
}

try renderBackground(scale: 1.0, to: out1x)
try renderBackground(scale: 2.0, to: out2x)
SWIFT_BG

tiffutil -cathidpicheck "$WORK_DIR/bg_1x.png" "$WORK_DIR/bg_2x.png" -out "$STAGE_DIR/.background/background.tiff"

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
        set the bounds of container window to {200, 140, 860, 540}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 104
        set text size of viewOptions to 13
        set background picture of viewOptions to (POSIX file "$MOUNT_DIR/.background/background.tiff" as alias)
        set position of item "VoltScope.app" of container window to {175, 200}
        set position of item "Applications" of container window to {485, 200}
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
