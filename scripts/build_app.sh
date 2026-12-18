#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/NVControl.app"
SIGN_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/NVControl-build.XXXXXX")"
trap 'rm -rf "$SIGN_ROOT"' EXIT
SIGN_APP="$SIGN_ROOT/NVControl.app"
ICONSET="$SIGN_ROOT/AppIcon.iconset"
ICON_PNG="$SIGN_ROOT/icon_1024.png"
ICON_SVG="$ROOT/assets/nvidia_eye.svg"

cd "$ROOT"
echo "[1/4] Building NVControl (release)..."
# shellcheck disable=SC2086
swift build -c release ${SWIFT_BUILD_FLAGS:-}

BIN="$ROOT/.build/release/NVControl"
if [ ! -x "$BIN" ]; then
  echo "STOP: built binary not found at $BIN" >&2
  exit 1
fi

echo "[2/4] Rendering NVIDIA eye vector icon into AppIcon.icns..."
rm -rf "$APP" "$SIGN_APP" "$ICONSET" "$ICON_PNG"
mkdir -p "$SIGN_APP/Contents/MacOS" "$SIGN_APP/Contents/Resources" "$ICONSET"

if [ ! -f "$ICON_SVG" ]; then
  echo "STOP: icon SVG missing at $ICON_SVG" >&2
  exit 1
fi

# Render official NVIDIA eye SVG path directly via pure CoreGraphics (zero XPC, exact W3C SVG math)
swift - "$ICON_PNG" "$SIGN_APP/Contents/Resources/MenuBarIcon@2x.png" <<'SWIFT'
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments[1]
let menuBarOutPath = CommandLine.arguments[2]
let pathData = "M8.948 8.798v-1.43a6.7 6.7 0 0 1 .424-.018c3.922-.124 6.493 3.374 6.493 3.374s-2.774 3.851-5.75 3.851c-.398 0-.787-.062-1.158-.185v-4.346c1.528.185 1.837.857 2.747 2.385l2.04-1.714s-1.492-1.952-4-1.952a6.016 6.016 0 0 0-.796.035m0-4.735v2.138l.424-.027c5.45-.185 9.01 4.47 9.01 4.47s-4.08 4.964-8.33 4.964c-.37 0-.733-.035-1.095-.097v1.325c.3.035.61.062.91.062 3.957 0 6.82-2.023 9.593-4.408.459.371 2.34 1.263 2.73 1.652-2.633 2.208-8.772 3.984-12.253 3.984-.335 0-.653-.018-.971-.053v1.864H24V4.063zm0 10.326v1.131c-3.657-.654-4.673-4.46-4.673-4.46s1.758-1.944 4.673-2.262v1.237H8.94c-1.528-.186-2.73 1.245-2.73 1.245s.68 2.412 2.739 3.11M2.456 10.9s2.164-3.197 6.5-3.533V6.201C4.153 6.59 0 10.653 0 10.653s2.35 6.802 8.948 7.42v-1.237c-4.84-.6-6.492-5.936-6.492-5.936z"

func parseSVGPath(_ d: String) -> CGPath {
    let re = try! NSRegularExpression(pattern: "[a-zA-Z]|[-+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][-+]?\\d+)?")
    let ns = d as NSString
    let tokens = re.matches(in: d, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }

    let path = CGMutablePath()
    var i = 0
    var cmd: Character = "M"
    var cx: Double = 0, cy: Double = 0
    var sx: Double = 0, sy: Double = 0
    var lastCtrlX: Double = 0, lastCtrlY: Double = 0
    var prevCmd: Character = " "

    func nextNum() -> Double {
        let v = Double(tokens[i])!
        i += 1
        return v
    }

    func addArc(rx inRx: Double, ry inRy: Double, phiDeg: Double, largeArc: Bool, sweep: Bool, x2: Double, y2: Double) {
        let x1 = cx, y1 = cy
        if x1 == x2 && y1 == y2 { return }
        var rx = abs(inRx), ry = abs(inRy)
        if rx == 0 || ry == 0 {
            path.addLine(to: CGPoint(x: x2, y: y2))
            cx = x2; cy = y2
            return
        }
        let phi = phiDeg * .pi / 180.0
        let cosP = cos(phi), sinP = sin(phi)
        let dx2 = (x1 - x2) / 2.0, dy2 = (y1 - y2) / 2.0
        let x1p = cosP * dx2 + sinP * dy2
        let y1p = -sinP * dx2 + cosP * dy2
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1.0 {
            let s = sqrt(lambda)
            rx *= s; ry *= s
        }
        let num = max(0.0, rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p)
        let den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        let sign = (largeArc == sweep) ? -1.0 : 1.0
        let coef = sign * sqrt(num / max(den, 1e-12))
        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * -(ry * x1p / rx)
        let ux = (x1p - cxp) / rx, uy = (y1p - cyp) / ry
        let vx = (-x1p - cxp) / rx, vy = (-y1p - cyp) / ry
        func vecAngle(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) -> Double {
            let dot = ax * bx + ay * by
            let len = sqrt((ax * ax + ay * ay) * (bx * bx + by * by))
            var ang = acos(min(max(dot / max(len, 1e-12), -1.0), 1.0))
            if ax * by - ay * bx < 0 { ang = -ang }
            return ang
        }
        let theta1 = vecAngle(1, 0, ux, uy)
        var dTheta = vecAngle(ux, uy, vx, vy)
        if !sweep && dTheta > 0 { dTheta -= 2 * .pi }
        if sweep && dTheta < 0 { dTheta += 2 * .pi }

        let centerX = cosP * cxp - sinP * cyp + (x1 + x2) / 2.0
        let centerY = sinP * cxp + cosP * cyp + (y1 + y2) / 2.0
        let segs = max(1, Int(ceil(abs(dTheta) / (.pi / 4.0))))
        let step = dTheta / Double(segs)
        let alpha = (4.0 / 3.0) * tan(step / 4.0)

        for k in 0..<segs {
            let t1 = theta1 + Double(k) * step
            let t2 = t1 + step
            let c1 = cos(t1), s1 = sin(t1), c2 = cos(t2), s2 = sin(t2)
            let p1x = c1 - alpha * s1, p1y = s1 + alpha * c1
            let p2x = c2 + alpha * s2, p2y = s2 - alpha * c2
            func mapPt(_ ex: Double, _ ey: Double) -> CGPoint {
                CGPoint(
                    x: cosP * (rx * ex) - sinP * (ry * ey) + centerX,
                    y: sinP * (rx * ex) + cosP * (ry * ey) + centerY
                )
            }
            path.addCurve(to: mapPt(c2, s2), control1: mapPt(p1x, p1y), control2: mapPt(p2x, p2y))
        }
        cx = x2; cy = y2
    }

    while i < tokens.count {
        let tok = tokens[i]
        if tok.count == 1, let ch = tok.first, ch.isLetter {
            cmd = ch
            i += 1
            if cmd == "z" || cmd == "Z" {
                path.closeSubpath()
                cx = sx; cy = sy
                prevCmd = cmd
                continue
            }
        }
        switch cmd {
        case "M", "m":
            let nx = nextNum(), ny = nextNum()
            let x = (cmd == "m") ? cx + nx : nx
            let y = (cmd == "m") ? cy + ny : ny
            path.move(to: CGPoint(x: x, y: y))
            cx = x; cy = y; sx = x; sy = y
            cmd = (cmd == "m") ? "l" : "L"
        case "L", "l":
            let nx = nextNum(), ny = nextNum()
            let x = (cmd == "l") ? cx + nx : nx
            let y = (cmd == "l") ? cy + ny : ny
            path.addLine(to: CGPoint(x: x, y: y))
            cx = x; cy = y
        case "H", "h":
            let nx = nextNum()
            let x = (cmd == "h") ? cx + nx : nx
            path.addLine(to: CGPoint(x: x, y: cy))
            cx = x
        case "V", "v":
            let ny = nextNum()
            let y = (cmd == "v") ? cy + ny : ny
            path.addLine(to: CGPoint(x: cx, y: y))
            cy = y
        case "C", "c":
            let x1 = nextNum(), y1 = nextNum(), x2 = nextNum(), y2 = nextNum(), x = nextNum(), y = nextNum()
            let rel = (cmd == "c")
            let p1 = CGPoint(x: rel ? cx + x1 : x1, y: rel ? cy + y1 : y1)
            let p2 = CGPoint(x: rel ? cx + x2 : x2, y: rel ? cy + y2 : y2)
            let p = CGPoint(x: rel ? cx + x : x, y: rel ? cy + y : y)
            path.addCurve(to: p, control1: p1, control2: p2)
            lastCtrlX = Double(p2.x); lastCtrlY = Double(p2.y)
            cx = Double(p.x); cy = Double(p.y)
        case "S", "s":
            let x2 = nextNum(), y2 = nextNum(), x = nextNum(), y = nextNum()
            let rel = (cmd == "s")
            let c1x: Double, c1y: Double
            if "CcSs".contains(prevCmd) {
                c1x = 2 * cx - lastCtrlX; c1y = 2 * cy - lastCtrlY
            } else {
                c1x = cx; c1y = cy
            }
            let p2 = CGPoint(x: rel ? cx + x2 : x2, y: rel ? cy + y2 : y2)
            let p = CGPoint(x: rel ? cx + x : x, y: rel ? cy + y : y)
            path.addCurve(to: p, control1: CGPoint(x: c1x, y: c1y), control2: p2)
            lastCtrlX = Double(p2.x); lastCtrlY = Double(p2.y)
            cx = Double(p.x); cy = Double(p.y)
        case "A", "a":
            let rx = nextNum(), ry = nextNum(), rot = nextNum(), la = nextNum() != 0, sw = nextNum() != 0
            let nx = nextNum(), ny = nextNum()
            let x = (cmd == "a") ? cx + nx : nx
            let y = (cmd == "a") ? cy + ny : ny
            addArc(rx: rx, ry: ry, phiDeg: rot, largeArc: la, sweep: sw, x2: x, y2: y)
        default:
            break
        }
        prevCmd = cmd
    }
    return path
}

let px = 1024
let s = CGFloat(px)
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(
    data: nil,
    width: px,
    height: px,
    bitsPerComponent: 8,
    bytesPerRow: px * 4,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Apple HIG macOS squircle geometry (824x824 inside 1024x1024)
let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: iconRect, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Soft macOS Dock elevation shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 28, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.52))
ctx.addPath(squircle)
ctx.setFillColor(CGColor(red: 0.09, green: 0.105, blue: 0.125, alpha: 1.0))
ctx.fillPath()
ctx.restoreGState()

// Matte dark graphite squircle surface + subtle top glass sheen
ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()
let bgGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.125, green: 0.141, blue: 0.165, alpha: 1.0),
        CGColor(red: 0.067, green: 0.078, blue: 0.094, alpha: 1.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

let topSheen = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.11),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(topSheen, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 710), options: [])

// Official NVIDIA eye vector path (viewBox 0..24, vertically centered around y=12, flipped for CoreGraphics Y-up)
let eyePath = parseSVGPath(pathData)
let bbox = eyePath.boundingBoxOfPath
let targetW: CGFloat = 580.0
let scale = targetW / bbox.width
let tx = 512.0 - (bbox.midX * scale)
let ty = 512.0 + (bbox.midY * scale)
var xf = CGAffineTransform(translationX: tx, y: ty).scaledBy(x: scale, y: -scale)
let transformedEye = eyePath.copy(using: &xf)!

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 16, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.48))
ctx.addPath(transformedEye)
ctx.setFillColor(CGColor(red: 0.463, green: 0.725, blue: 0.0, alpha: 1.0))
ctx.fillPath()
ctx.restoreGState()

// Refined vertical gradient fill over the eye emblem (#88D40E -> #69AA00)
ctx.saveGState()
ctx.addPath(transformedEye)
ctx.clip()
let nvGrad = CGGradient(
    colorsSpace: cs,
    colors: [
        CGColor(red: 0.533, green: 0.831, blue: 0.055, alpha: 1.0),
        CGColor(red: 0.420, green: 0.678, blue: 0.0, alpha: 1.0)
    ] as CFArray,
    locations: [0.0, 1.0]
)!
let eb = transformedEye.boundingBoxOfPath
ctx.drawLinearGradient(nvGrad, start: CGPoint(x: eb.midX, y: eb.maxY), end: CGPoint(x: eb.midX, y: eb.minY), options: [])
ctx.restoreGState()

ctx.restoreGState()

// Crisp subtle macOS rim border
ctx.saveGState()
ctx.addPath(squircle)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.13))
ctx.setLineWidth(3.0)
ctx.strokePath()
ctx.restoreGState()

let cgImg = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, cgImg, nil)
guard CGImageDestinationFinalize(dest) else { exit(1) }

// Also render a crisp 36x36 monochrome black template silhouette for macOS Menu Bar (@2x for 18x18 pt)
let mbPx = 36
let mbCtx = CGContext(
    data: nil,
    width: mbPx,
    height: mbPx,
    bitsPerComponent: 8,
    bytesPerRow: mbPx * 4,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!
mbCtx.setAllowsAntialiasing(true)
mbCtx.setShouldAntialias(true)
let mbTargetW: CGFloat = 32.0
let mbScale = mbTargetW / bbox.width
let mbTx = 18.0 - (bbox.midX * mbScale)
let mbTy = 18.0 + (bbox.midY * mbScale)
var mbXf = CGAffineTransform(translationX: mbTx, y: mbTy).scaledBy(x: mbScale, y: -mbScale)
let mbEye = eyePath.copy(using: &mbXf)!
mbCtx.addPath(mbEye)
mbCtx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1.0))
mbCtx.fillPath()
let mbImg = mbCtx.makeImage()!
let mbDest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: menuBarOutPath) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(mbDest, mbImg, nil)
guard CGImageDestinationFinalize(mbDest) else { exit(1) }
SWIFT

sips -z 18 18 "$SIGN_APP/Contents/Resources/MenuBarIcon@2x.png" --out "$SIGN_APP/Contents/Resources/MenuBarIcon.png" >/dev/null

for pair in \
  "16:icon_16x16.png" \
  "32:icon_16x16@2x.png" \
  "32:icon_32x32.png" \
  "64:icon_32x32@2x.png" \
  "128:icon_128x128.png" \
  "256:icon_128x128@2x.png" \
  "256:icon_256x256.png" \
  "512:icon_256x256@2x.png" \
  "512:icon_512x512.png" \
  "1024:icon_512x512@2x.png"
do
  sz="${pair%%:*}"
  name="${pair##*:}"
  sips -z "$sz" "$sz" "$ICON_PNG" --out "$ICONSET/$name" >/dev/null
done

python3 - "$ICONSET" "$SIGN_APP/Contents/Resources/AppIcon.icns" <<'PY'
import pathlib, struct, sys
iconset = pathlib.Path(sys.argv[1])
out_icns = pathlib.Path(sys.argv[2])
mapping = [
    (b"icp4", "icon_16x16.png"),
    (b"ic11", "icon_16x16@2x.png"),
    (b"icp5", "icon_32x32.png"),
    (b"ic12", "icon_32x32@2x.png"),
    (b"ic07", "icon_128x128.png"),
    (b"ic13", "icon_128x128@2x.png"),
    (b"ic08", "icon_256x256.png"),
    (b"ic14", "icon_256x256@2x.png"),
    (b"ic09", "icon_512x512.png"),
    (b"ic10", "icon_512x512@2x.png"),
]
chunks = bytearray()
for ostype, name in mapping:
    data = (iconset / name).read_bytes()
    chunks += ostype + struct.pack(">I", len(data) + 8) + data
out_icns.write_bytes(b"icns" + struct.pack(">I", len(chunks) + 8) + chunks)
PY
rm -rf "$ICONSET"

echo "[3/4] Assembling NVControl.app bundle..."
cp "$BIN" "$SIGN_APP/Contents/MacOS/NVControl"
chmod 755 "$SIGN_APP/Contents/MacOS/NVControl"
strip -x "$SIGN_APP/Contents/MacOS/NVControl" 2>/dev/null || true
SMI_SRC="$ROOT/assets/helpers/nvmtl-smi"
mkdir -p "$SIGN_APP/Contents/Helpers" "$SIGN_APP/Contents/Resources/Licenses"
install -m 755 "$SMI_SRC" "$SIGN_APP/Contents/Helpers/nvmtl-smi"
ditto --norsrc --noextattr "$ROOT/assets/helpers/licenses" "$SIGN_APP/Contents/Resources/Licenses/nvmtl-smi"
cp "$ROOT/LICENSE" "$SIGN_APP/Contents/Resources/Licenses/NVControl.txt"
cp "$ROOT/CREDITS.md" "$SIGN_APP/Contents/Resources/Licenses/CREDITS.md"
if [ -d "$ROOT/assets/models" ]; then
  mkdir -p "$SIGN_APP/Contents/Resources/Models"
  cp "$ROOT/assets/models"/*.nvmesh.zlib "$SIGN_APP/Contents/Resources/Models/" 2>/dev/null || true
  cp "$ROOT/assets/models"/*.bin.zlib "$SIGN_APP/Contents/Resources/Models/" 2>/dev/null || true
  cp "$ROOT/assets/models"/*.jpg "$SIGN_APP/Contents/Resources/Models/" 2>/dev/null || true
fi

cat > "$SIGN_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh-Hans</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
        <string>en</string>
        <string>vi</string>
        <string>bn</string>
        <string>ru</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>NVControl</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.geekaudio.NVControl</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>NVControl</string>
    <key>CFBundleDisplayName</key>
    <string>NVControl</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.1.11</string>
    <key>CFBundleVersion</key>
    <string>48</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <false/>
</dict>
</plist>
PLIST

echo "[4/4] Signing NVControl.app..."
xattr -cr "$SIGN_APP"
# Preserve the helper signature shared with the driver release.
codesign --verify --strict "$SIGN_APP/Contents/Helpers/nvmtl-smi"
codesign --force --sign - --timestamp=none "$SIGN_APP"
cmp "$SMI_SRC" "$SIGN_APP/Contents/Helpers/nvmtl-smi"
codesign --verify --deep --strict "$SIGN_APP"
rm -rf "$APP"
mkdir -p "$DIST"
ditto --norsrc --noextattr "$SIGN_APP" "$APP"
xattr -cr "$APP" 2>/dev/null || true
codesign --verify --deep --strict "$APP"
echo "DONE: $APP"
