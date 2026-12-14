#!/usr/bin/env bash
# Builds the release executable, assembles build/Robosled.app, signs it and verifies the signature.
#
#   scripts/bundle.sh [--ad-hoc | --identity NAME --keychain PATH] [--version X.Y.Z[-PRE]]
#
# --ad-hoc (the default) signs with no identity, for local use and checks. --identity signs with
# that identity from the keychain at PATH and nowhere else, with a secure timestamp. Both sign with
# the hardened runtime. --version defaults to 0.0.0; a pre-release suffix (0.1.0-rc1) is dropped
# from the bundle's version keys, which Apple requires to be integers.
set -euo pipefail

usage() {
    echo "usage: $0 [--ad-hoc | --identity NAME --keychain PATH] [--version X.Y.Z[-PRE]]" >&2
    exit 64
}

ad_hoc=0
identity=""
keychain=""
version="0.0.0"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --ad-hoc) ad_hoc=1; shift ;;
        --identity) [ "$#" -ge 2 ] && [ -n "$2" ] || usage; identity="$2"; shift 2 ;;
        --keychain) [ "$#" -ge 2 ] && [ -n "$2" ] || usage; keychain="$2"; shift 2 ;;
        --version) [ "$#" -ge 2 ] || usage; version="$2"; shift 2 ;;
        *) echo "unknown argument: $1" >&2; usage ;;
    esac
done
if [ "$ad_hoc" -eq 1 ] && { [ -n "$identity" ] || [ -n "$keychain" ]; }; then
    echo "--ad-hoc signs with no identity; it takes neither --identity nor --keychain" >&2
    usage
fi
if { [ -n "$identity" ] && [ -z "$keychain" ]; } || { [ -z "$identity" ] && [ -n "$keychain" ]; }; then
    echo "--identity and --keychain go together" >&2
    usage
fi
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]]; then
    echo "--version must be X.Y.Z or X.Y.Z-PRE, got: $version" >&2
    exit 64
fi
# CFBundleShortVersionString is three period-separated integers and CFBundleVersion one to three;
# both get the release's X.Y.Z.
bundle_version="${version%%-*}"

if [ -n "$keychain" ]; then
    if [ ! -f "$keychain" ]; then
        echo "no keychain at $keychain" >&2
        exit 66
    fi
    keychain="$(cd "$(dirname "$keychain")" && pwd)/$(basename "$keychain")"
    # Signing from a locked keychain would ask for its password; ask the owner to unlock it instead.
    # SecKeychainGetStatus reads the lock state without unlocking or prompting.
    lock=0
    /usr/bin/python3 -I - "$keychain" <<'PY' || lock=$?
import ctypes, sys
sec = ctypes.CDLL("/System/Library/Frameworks/Security.framework/Security")
keychain = ctypes.c_void_p()
status = ctypes.c_uint32(0)
if sec.SecKeychainOpen(sys.argv[1].encode(), ctypes.byref(keychain)) != 0:
    sys.exit(2)
if sec.SecKeychainGetStatus(keychain, ctypes.byref(status)) != 0:
    sys.exit(2)
sys.exit(0 if status.value & 1 else 1)
PY
    if [ "$lock" -eq 1 ]; then
        echo "The signing keychain is locked: please run 'security unlock-keychain $keychain' once, then run this again." >&2
        exit 75
    elif [ "$lock" -ne 0 ]; then
        echo "$keychain is not a keychain this Mac can read" >&2
        exit 66
    fi
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

swift build -c release --arch arm64
bin="$(swift build -c release --arch arm64 --show-bin-path)"

app="build/Robosled.app"
work="build/icon"
rm -rf "$app" "$work"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/AppIcon.iconset"
cp "$bin/robosled-menubar" "$app/Contents/MacOS/robosled-menubar"
# The linker leaves a debug map (OSO and SO entries) naming the build directory's object files, so
# the build machine's paths would ship. strip -S removes the debug symbol table entries; it must
# run before codesign, which seals the file's bytes.
strip -S "$app/Contents/MacOS/robosled-menubar"

# The icon is the menu bar glyph itself, idle: the head with its eyes. MenuBarIcon.swift is compiled
# beside a copy of IconState's cases (a case added there and not here fails this compile), and the
# glyph is drawn light on a dark tile, what it draws centred: idle leaves the parcels' column empty.
sed '/^import RobosledKit$/d' Sources/RobosledMenubar/MenuBarIcon.swift >"$work/MenuBarIcon.swift"
cat >"$work/main.swift" <<'SWIFT'
import AppKit

enum IconState: Equatable { case idle, running(Int), waiting(running: Int, waiting: Int), pressure, unavailable }

let glyph = MenuBarIcon.image(for: .idle)
let light = NSImage(size: glyph.size, flipped: false) { rect in
    glyph.draw(in: rect)
    NSColor.white.set()
    rect.fill(using: .sourceAtop)
    return true
}

/// What the glyph draws, in its own points (y up): the box less its empty margins.
let ink: NSRect = {
    let scale = 40, wide = Int(glyph.size.width) * scale, high = Int(glyph.size.height) * scale
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    glyph.draw(in: NSRect(x: 0, y: 0, width: wide, height: high))
    NSGraphicsContext.restoreGraphicsState()
    var (minX, maxX, minY, maxY) = (wide, -1, high, -1)
    for y in 0..<high { for x in 0..<wide where rep.colorAt(x: x, y: y)!.alphaComponent > 0.02 {
        (minX, maxX, minY, maxY) = (min(minX, x), max(maxX, x), min(minY, y), max(maxY, y))
    } }
    let k = CGFloat(scale)  // colorAt counts rows from the top
    return NSRect(x: CGFloat(minX) / k, y: glyph.size.height - CGFloat(maxY + 1) / k,
                  width: CGFloat(maxX + 1 - minX) / k, height: CGFloat(maxY + 1 - minY) / k)
}()

func png(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let unit = CGFloat(pixels) / 1024
    // The macOS icon grid: an 824-point tile centred on a 1024-point canvas.
    let tile = NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
    NSColor(calibratedWhite: 0.16, alpha: 1).setFill()
    NSBezierPath(roundedRect: tile, xRadius: 185 * unit, yRadius: 185 * unit).fill()
    // The glyph's 22-point width fills the tile's inner square; what it draws is centred on it.
    let inner = tile.insetBy(dx: 132 * unit, dy: 132 * unit), k = inner.width / glyph.size.width
    let origin = NSPoint(x: inner.midX - ink.midX * k, y: inner.midY - ink.midY * k)
    light.draw(in: NSRect(x: origin.x, y: origin.y, width: inner.width, height: glyph.size.height * k))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try png(pixels: points * scale).write(to: set.appendingPathComponent(name))
    }
}
SWIFT
xcrun swiftc -O -swift-version 6 -o "$work/make-icon" "$work/main.swift" "$work/MenuBarIcon.swift"
"$work/make-icon" "$work/AppIcon.iconset"
iconutil -c icns -o "$app/Contents/Resources/AppIcon.icns" "$work/AppIcon.iconset"

plist="$app/Contents/Info.plist"
cp Resources/Info.plist "$plist"
plutil -replace CFBundleShortVersionString -string "$bundle_version" "$plist"
plutil -replace CFBundleVersion -string "$bundle_version" "$plist"
plutil -replace CFBundleIconFile -string AppIcon "$plist"
plutil -lint "$plist" >/dev/null

if [ -n "$identity" ]; then
    codesign --force --options runtime --timestamp --keychain "$keychain" --sign "$identity" "$app"
else
    codesign --force --options runtime --timestamp=none --sign - "$app"
fi
codesign --verify --strict --deep --verbose=2 "$app"
echo "bundled $app $version (bundle version $bundle_version)"
