#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/NVControl.app"
DMG_WORK="$(mktemp -d "${TMPDIR:-/tmp}/NVControl-dmg.XXXXXX")"
trap 'rm -rf "$DMG_WORK"' EXIT
STAGE="$DMG_WORK/dmg_stage"
BG_PNG="$DMG_WORK/dmg_background.png"
RW_DMG="$DMG_WORK/NVControl-rw.dmg"

if [ ! -d "$APP" ] || [ "${REBUILD_APP:-0}" = "1" ]; then
  bash "$ROOT/scripts/build_app.sh"
fi

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
OUT_DMG="$DIST/NVControl-v${VERSION}-macos-x86_64.dmg"
OUT_ZIP="$DIST/NVControl-v${VERSION}-macos-x86_64.zip"

echo "[1/4] Rendering Retina drag-and-drop Finder background for NVControl v${VERSION}..."
rm -rf "$STAGE" "$BG_PNG" "$RW_DMG" "$OUT_DMG" "$OUT_ZIP"

swift - "$BG_PNG" "$VERSION" <<'SWIFT'
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments[1]
let version = CommandLine.arguments[2]

// 1200x760 Retina canvas (600x380 logical Finder window at 2x)
let w = 1200
let h = 760
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(
    data: nil,
    width: w,
    height: h,
    bitsPerComponent: 8,
    bytesPerRow: w * 4,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Dark graphite Apple-Pro background gradient (#16191E -> #0E1014)
let bgGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.094, green: 0.106, blue: 0.125, alpha: 1.0),
        CGColor(red: 0.055, green: 0.063, blue: 0.078, alpha: 1.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 600, y: 760), end: CGPoint(x: 600, y: 0), options: [])

// Subtle ambient NVIDIA emerald radial aura behind the center arrow
let glowGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.463, green: 0.725, blue: 0.0, alpha: 0.12),
        CGColor(red: 0.463, green: 0.725, blue: 0.0, alpha: 0.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawRadialGradient(
    glowGrad,
    startCenter: CGPoint(x: 600, y: 390),
    startRadius: 10,
    endCenter: CGPoint(x: 600, y: 390),
    endRadius: 340,
    options: []
)

// Subtle drop-target rounded frame slots matching Finder icon positions (left: 160,190 -> 320,380; right: 440,190 -> 880,380)
for cx in [320.0, 880.0] {
    let slot = CGRect(x: cx - 128, y: 274, width: 256, height: 256)
    let path = CGPath(roundedRect: slot, cornerWidth: 44, cornerHeight: 44, transform: nil)
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.025))
    ctx.fillPath()
    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
    ctx.setLineWidth(2.0)
    ctx.strokePath()
    ctx.restoreGState()
}

// Clean restrained NVIDIA emerald drag arrow between slots
ctx.saveGState()
ctx.setStrokeColor(CGColor(red: 0.463, green: 0.725, blue: 0.0, alpha: 0.92))
ctx.setLineWidth(7.0)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.move(to: CGPoint(x: 515, y: 402))
ctx.addLine(to: CGPoint(x: 682, y: 402))
ctx.move(to: CGPoint(x: 652, y: 432))
ctx.addLine(to: CGPoint(x: 686, y: 402))
ctx.addLine(to: CGPoint(x: 652, y: 372))
ctx.strokePath()
ctx.restoreGState()

func drawCenteredText(_ text: String, y: CGFloat, size: CGFloat, weight: CTFontSymbolicTraits?, color: CGColor) {
    var font = CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
    if let traits = weight,
       let styled = CTFontCreateCopyWithSymbolicTraits(font, size, nil, traits, traits) {
        font = styled
    }
    let attrs: [CFString: Any] = [
        kCTFontAttributeName: font,
        kCTForegroundColorAttributeName: color
    ]
    let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
    let line = CTLineCreateWithAttributedString(attrStr)
    let bounds = CTLineGetBoundsWithOptions(line, [])
    let x = (CGFloat(w) - bounds.width) * 0.5
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

drawCenteredText(
    "NVControl",
    y: 662,
    size: 40,
    weight: .boldTrait,
    color: CGColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
)
drawCenteredText(
    "拖入 Applications 安装  ·  Drag into Applications to install",
    y: 604,
    size: 22,
    weight: nil,
    color: CGColor(red: 0.64, green: 0.68, blue: 0.74, alpha: 1.0)
)

func drawTextCenteredAt(_ text: String, centerX: CGFloat, y: CGFloat, size: CGFloat, weight: CTFontSymbolicTraits?, color: CGColor) {
    var font = CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
    if let traits = weight,
       let styled = CTFontCreateCopyWithSymbolicTraits(font, size, nil, traits, traits) {
        font = styled
    }
    let attrs: [CFString: Any] = [
        kCTFontAttributeName: font,
        kCTForegroundColorAttributeName: color
    ]
    let attrStr = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
    let line = CTLineCreateWithAttributedString(attrStr)
    let bounds = CTLineGetBoundsWithOptions(line, [])
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: centerX - bounds.width * 0.5, y: y)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

// Finder does not expose a per-window icon-label color. Paint a white label on
// a dark pill and reduce Finder's own label size so its black fallback blends in.
func drawFinderLabel(_ text: String, centerX: CGFloat) {
    let rect = CGRect(x: centerX - 126, y: 205, width: 252, height: 96)
    let path = CGPath(roundedRect: rect, cornerWidth: 24, cornerHeight: 24, transform: nil)
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setFillColor(CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()
    drawTextCenteredAt(
        text,
        centerX: centerX,
        y: 270,
        size: 24,
        weight: .boldTrait,
        color: CGColor(red: 0.98, green: 0.99, blue: 1.0, alpha: 1.0)
    )
}

drawFinderLabel("NVControl", centerX: 320)
drawFinderLabel("Applications", centerX: 880)

drawCenteredText(
    "v\(version)  ·  NVIDIA Control Panel for macOS (GTX 16 / RTX 20–50)",
    y: 78,
    size: 19,
    weight: nil,
    color: CGColor(red: 0.48, green: 0.52, blue: 0.58, alpha: 1.0)
)

let cgImg = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL, UTType.png.identifier as CFString, 1, nil)!
let imageProperties: [CFString: Any] = [
    kCGImagePropertyDPIWidth: 144.0,
    kCGImagePropertyDPIHeight: 144.0
]
CGImageDestinationAddImage(dest, cgImg, imageProperties as CFDictionary)
guard CGImageDestinationFinalize(dest) else { exit(1) }
SWIFT

echo "[2/4] Staging NVControl.app + /Applications symlink..."
mkdir -p "$STAGE/.background"
ditto --norsrc --noextattr --noacl "$APP" "$STAGE/NVControl.app"
xattr -cr "$STAGE/NVControl.app"
codesign --verify --deep --strict "$STAGE/NVControl.app"
ln -s /Applications "$STAGE/Applications"
cp "$BG_PNG" "$STAGE/.background/background.png"
if [ -f "$APP/Contents/Resources/AppIcon.icns" ]; then
  cp "$APP/Contents/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
fi

echo "[3/4] Creating and styling macOS drag-and-drop DMG..."
hdiutil create \
  -volname "NVControl" \
  -srcfolder "$STAGE" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  "$RW_DMG" >/dev/null

MOUNT_DIR=""
if ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" 2>/dev/null)"; then
  MOUNT_DIR="$(printf '%s\n' "$ATTACH_OUT" | awk '/\/Volumes\// { idx = index($0, "/Volumes/"); print substr($0, idx); exit }')"
fi

if [ -n "$MOUNT_DIR" ] && [ -d "$MOUNT_DIR" ]; then
  VOLUME_NAME="$(basename "$MOUNT_DIR")"
  if command -v SetFile >/dev/null 2>&1; then
    SetFile -a C "$MOUNT_DIR" 2>/dev/null || true
    SetFile -a V "$MOUNT_DIR/.background" 2>/dev/null || true
  fi
  # Best-effort Finder layout styling (gracefully skips if running headless/sandboxed)
  osascript <<OSA 2>/dev/null || true
tell application "Finder"
    tell disk "$VOLUME_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {220, 160, 820, 540}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 104
        set text size of viewOptions to 10
        set backgroundFile to POSIX file "$MOUNT_DIR/.background/background.png"
        set background picture of viewOptions to backgroundFile
        set position of item "NVControl.app" of container window to {160, 184}
        set position of item "Applications" of container window to {440, 184}
        close
        open
        update without registering applications
        delay 1
        close
    end tell
end tell
OSA
  sync
  hdiutil detach "$MOUNT_DIR" -force >/dev/null 2>&1 || hdiutil detach "$MOUNT_DIR" >/dev/null 2>&1 || true
fi

hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$OUT_DMG" >/dev/null

echo "[4/4] Verifying DMG & building companion ZIP..."
hdiutil verify "$OUT_DMG" >/dev/null
xattr -cr "$STAGE/NVControl.app"
codesign --verify --deep --strict "$STAGE/NVControl.app"
ditto -c -k --sequesterRsrc --norsrc --noextattr --noacl \
  --keepParent "$STAGE/NVControl.app" "$OUT_ZIP"
rm -rf "$STAGE" "$RW_DMG" "$BG_PNG"

shasum -a 256 "$OUT_DMG" "$OUT_ZIP"
ls -lh "$OUT_DMG" "$OUT_ZIP"
echo "DONE: $OUT_DMG"
