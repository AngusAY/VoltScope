#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

UNIVERSAL=0
PACKAGE=0
APP_VERSION="${VOLTSCOPE_VERSION:-1.0.0}"
BUILD_NUMBER="${VOLTSCOPE_BUILD:-1}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --universal)
            UNIVERSAL=1
            shift
            ;;
        --package)
            PACKAGE=1
            shift
            ;;
        --version)
            APP_VERSION="${2:?Missing value for --version}"
            shift 2
            ;;
        --build)
            BUILD_NUMBER="${2:?Missing value for --build}"
            shift 2
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

APP_VERSION="${APP_VERSION#v}"
SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
ARCH_LABEL="universal"
if [[ "$UNIVERSAL" -eq 0 ]]; then
    ARCH_LABEL="$(uname -m)"
fi

if [[ "$UNIVERSAL" -eq 1 ]]; then
    echo "==> Building universal (arm64 + x86_64) release binaries..."
    swift build -c release --arch arm64 --arch x86_64
    BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
else
    echo "==> Building release binaries (VoltScope, voltscope-smc, voltscope-cli)..."
    swift build -c release
    BIN_DIR="$(swift build -c release --show-bin-path)"
fi

APP_DIR="$ROOT_DIR/dist/VoltScope.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
HELPERS_DIR="$CONTENTS_DIR/Helpers"
DAEMONS_DIR="$CONTENTS_DIR/Library/LaunchDaemons"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$HELPERS_DIR" "$DAEMONS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/VoltScope" "$MACOS_DIR/VoltScope"
cp "$BIN_DIR/voltscope-smc" "$HELPERS_DIR/voltscope-smc"
cp "$BIN_DIR/voltscope-cli" "$HELPERS_DIR/voltscope-cli"
chmod +x "$MACOS_DIR/VoltScope" "$HELPERS_DIR/voltscope-smc" "$HELPERS_DIR/voltscope-cli"

# Embed SwiftPM localization resource bundle and top-level .lproj folders
CHARGER_CORE_BUNDLE="$BIN_DIR/VoltScope_ChargerCore.bundle"
if [[ -d "$CHARGER_CORE_BUNDLE" ]]; then
    echo "==> Embedding ChargerCore localization resources..."
    ditto "$CHARGER_CORE_BUNDLE" "$RESOURCES_DIR/VoltScope_ChargerCore.bundle"
    LPROJ_SRC="$CHARGER_CORE_BUNDLE/Contents/Resources"
    if [[ ! -d "$LPROJ_SRC" ]]; then
        LPROJ_SRC="$CHARGER_CORE_BUNDLE"
    fi
    for lproj in "$LPROJ_SRC"/*.lproj; do
        if [[ -d "$lproj" ]]; then
            ditto "$lproj" "$RESOURCES_DIR/$(basename "$lproj")"
        fi
    done
else
    echo "Warning: VoltScope_ChargerCore.bundle not found in $BIN_DIR" >&2
fi

# Embed Sparkle.framework for in-app updates
SPARKLE_SRC="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ ! -d "$SPARKLE_SRC" ]]; then
    SPARKLE_SRC="$(find "$ROOT_DIR/.build" -path "*Sparkle.xcframework/*/Sparkle.framework" -type d | head -n 1 || true)"
fi
if [[ -z "$SPARKLE_SRC" || ! -d "$SPARKLE_SRC" ]]; then
    echo "Error: Sparkle.framework not found in .build artifacts." >&2
    exit 1
fi
echo "==> Embedding Sparkle.framework..."
ditto "$SPARKLE_SRC" "$FRAMEWORKS_DIR/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/VoltScope" 2>/dev/null || true

cat > "$DAEMONS_DIR/com.voltscope.smc-helper.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.voltscope.smc-helper</string>
    <key>BundleProgram</key>
    <string>Contents/Helpers/voltscope-smc</string>
    <key>ProgramArguments</key>
    <array>
        <string>Contents/Helpers/voltscope-smc</string>
        <string>--daemon</string>
    </array>
    <key>MachServices</key>
    <dict>
        <key>com.voltscope.smc-helper</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

cat > "$CONTENTS_DIR/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hant</string>
        <string>zh-Hans</string>
        <string>ja</string>
        <string>ko</string>
        <string>es</string>
        <string>de</string>
        <string>fr</string>
        <string>pt-BR</string>
        <string>it</string>
        <string>nl</string>
        <string>ru</string>
        <string>pl</string>
        <string>vi</string>
        <string>th</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>VoltScope</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.voltscope.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>VoltScope</string>
    <key>CFBundleDisplayName</key>
    <string>VoltScope</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <true/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
    <key>SUFeedURL</key>
    <string>https://github.com/AngusAY/VoltScope/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key>
    <string>LUS7qF+rtBXT4qSHrvpoqxFe4Li1Kl5Pa7ziY8rBkm4=</string>
    <key>SUEnableAutomaticChecks</key>
    <false/>
</dict>
</plist>
EOF

echo "==> Generating technical AppIcon.icns..."
ICONSET_DIR="$ROOT_DIR/dist/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" << 'SWIFT_ICON'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
let sizes: [(String, CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(px),
        pixelsHigh: Int(px),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: px, height: px)
    let inset = px * 0.08
    let bgRect = rect.insetBy(dx: inset, dy: inset)
    let radius = px * 0.22

    // Technical dark anodized aluminum instrument dial
    let path = NSBezierPath(roundedRect: bgRect, xRadius: radius, yRadius: radius)
    NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.16, alpha: 1.0).setFill()
    path.fill()
    NSColor(calibratedWhite: 0.34, alpha: 1.0).setStroke()
    path.lineWidth = max(1.0, px * 0.015)
    path.stroke()

    // Subtle oscilloscope reticle
    let gridColor = NSColor(calibratedWhite: 1.0, alpha: 0.10)
    gridColor.setStroke()
    for i in 1...3 {
        let frac = CGFloat(i) / 4.0
        let hLine = NSBezierPath()
        hLine.move(to: NSPoint(x: bgRect.minX + px * 0.08, y: bgRect.minY + bgRect.height * frac))
        hLine.line(to: NSPoint(x: bgRect.maxX - px * 0.08, y: bgRect.minY + bgRect.height * frac))
        hLine.lineWidth = max(0.5, px * 0.008)
        hLine.stroke()
    }

    // Precision bolt + waveform trace in semantic green
    let bolt = NSBezierPath()
    let cx = px * 0.5
    let cy = px * 0.5
    let s = px * 0.24
    bolt.move(to: NSPoint(x: cx + s * 0.12, y: cy + s * 1.15))
    bolt.line(to: NSPoint(x: cx - s * 0.72, y: cy - s * 0.06))
    bolt.line(to: NSPoint(x: cx - s * 0.04, y: cy - s * 0.06))
    bolt.line(to: NSPoint(x: cx - s * 0.16, y: cy - s * 1.15))
    bolt.line(to: NSPoint(x: cx + s * 0.72, y: cy + s * 0.08))
    bolt.line(to: NSPoint(x: cx + s * 0.04, y: cy + s * 0.08))
    bolt.close()
    NSColor(calibratedRed: 0.20, green: 0.78, blue: 0.35, alpha: 1.0).setFill()
    bolt.fill()

    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    }
}
SWIFT_ICON

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

SIGN_FLAGS=(--force --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    SIGN_FLAGS+=(--options runtime --timestamp)
    echo "==> Code-signing dist/VoltScope.app with identity: $SIGN_IDENTITY (hardened runtime)..."
else
    echo "==> Code-signing dist/VoltScope.app (ad-hoc; set CODESIGN_IDENTITY for Developer ID)..."
fi

codesign "${SIGN_FLAGS[@]}" "$HELPERS_DIR/voltscope-smc"
codesign "${SIGN_FLAGS[@]}" "$HELPERS_DIR/voltscope-cli"
if [[ -d "$FRAMEWORKS_DIR/Sparkle.framework" ]]; then
    SPARKLE_VER="$FRAMEWORKS_DIR/Sparkle.framework/Versions/B"
    codesign "${SIGN_FLAGS[@]}" "$SPARKLE_VER/XPCServices/Downloader.xpc"
    codesign "${SIGN_FLAGS[@]}" "$SPARKLE_VER/XPCServices/Installer.xpc"
    codesign "${SIGN_FLAGS[@]}" "$SPARKLE_VER/Autoupdate"
    codesign "${SIGN_FLAGS[@]}" "$SPARKLE_VER/Updater.app"
    codesign "${SIGN_FLAGS[@]}" "$FRAMEWORKS_DIR/Sparkle.framework"
fi
codesign "${SIGN_FLAGS[@]}" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

if [[ "$PACKAGE" -eq 1 ]]; then
    ZIP_PATH="$ROOT_DIR/dist/VoltScope-${APP_VERSION}-${ARCH_LABEL}.zip"
    DMG_PATH="$ROOT_DIR/dist/VoltScope-${APP_VERSION}-${ARCH_LABEL}.dmg"
    DMG_STAGE="$ROOT_DIR/dist/dmg-stage"
    SUMS_PATH="$ROOT_DIR/dist/SHA256SUMS.txt"

    echo "==> Packaging ZIP archive: $ZIP_PATH"
    rm -f "$ZIP_PATH" "$DMG_PATH" "$SUMS_PATH"
    ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

    echo "==> Packaging DMG disk image: $DMG_PATH"
    chmod +x "$ROOT_DIR/scripts/build-dmg.sh"
    "$ROOT_DIR/scripts/build-dmg.sh" "$APP_DIR" "$DMG_PATH" "$APP_VERSION"

    echo "==> Writing SHA-256 checksums: $SUMS_PATH"
    (cd "$ROOT_DIR/dist" && shasum -a 256 "$(basename "$DMG_PATH")" "$(basename "$ZIP_PATH")" > "$SUMS_PATH")
fi

echo "==> Done: $APP_DIR (v${APP_VERSION}, build ${BUILD_NUMBER})"
