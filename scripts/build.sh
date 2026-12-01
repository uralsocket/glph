#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
PROJECT_ROOT="$PWD"
BUILD_DIR="$PROJECT_ROOT/build"
DIST_DIR="$PROJECT_ROOT/dist"
APP_DIR="$DIST_DIR/glph.app"
SAVER_DIR="$DIST_DIR/glph.saver"
mkdir -p "$BUILD_DIR/module-cache" "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$SAVER_DIR/Contents/MacOS" "$SAVER_DIR/Contents/Resources"
export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/module-cache"
export SWIFT_MODULECACHE_PATH="$BUILD_DIR/module-cache"
ARCH="$(uname -m)"
COMMON=(-swift-version 5 -O -whole-module-optimization -target "$ARCH-apple-macosx13.0" -module-cache-path "$BUILD_DIR/module-cache" -framework AppKit -framework MetalKit -framework Metal -framework CoreText -framework ScreenSaver)
CORE=(Sources/Core/*.swift)
if xcrun metal -c Resources/Glyphs.metal -o "$BUILD_DIR/Glyphs.air" -mmacosx-version-min=13.0 2>"$BUILD_DIR/metal-build.log"; then
    xcrun metallib "$BUILD_DIR/Glyphs.air" -o "$BUILD_DIR/Glyphs.metallib"
    cp "$BUILD_DIR/Glyphs.metallib" "$APP_DIR/Contents/Resources/"
    cp "$BUILD_DIR/Glyphs.metallib" "$SAVER_DIR/Contents/Resources/"
    rm -f "$APP_DIR/Contents/Resources/Glyphs.metal" "$SAVER_DIR/Contents/Resources/Glyphs.metal"
else
    print "Optional Metal toolchain unavailable; using the system shader compiler at startup."
    rm -f "$APP_DIR/Contents/Resources/Glyphs.metallib" "$SAVER_DIR/Contents/Resources/Glyphs.metallib"
    cp Resources/Glyphs.metal "$APP_DIR/Contents/Resources/"
    cp Resources/Glyphs.metal "$SAVER_DIR/Contents/Resources/"
fi
xcrun swiftc "${COMMON[@]}" -emit-library -module-name glphSaver "${CORE[@]}" Sources/Saver/*.swift -o "$SAVER_DIR/Contents/MacOS/glphSaver"
xcrun swiftc "${COMMON[@]}" -parse-as-library -module-name glph "${CORE[@]}" Sources/App/*.swift -o "$APP_DIR/Contents/MacOS/glph"
python3 - "$APP_DIR" "$SAVER_DIR" <<'PY'
import plistlib, pathlib, sys
app, saver = map(pathlib.Path, sys.argv[1:])
common = dict(CFBundleDevelopmentRegion='ru', CFBundleShortVersionString='0.3.1', CFBundleVersion='5', LSMinimumSystemVersion='13.0', NSHighResolutionCapable=True)
for destination, values in [
    (app, dict(CFBundleName='glph', CFBundleDisplayName='glph', CFBundleIdentifier='local.glph.app', CFBundleExecutable='glph', CFBundlePackageType='APPL', CFBundleIconFile='glph', LSUIElement=True, NSPrincipalClass='NSApplication')),
    (saver, dict(CFBundleName='glph', CFBundleIdentifier='local.glph.saver', CFBundleExecutable='glphSaver', CFBundlePackageType='BNDL', NSPrincipalClass='glphSaverView'))
]:
    with (destination / 'Contents' / 'Info.plist').open('wb') as f: plistlib.dump(common | values, f)
PY
if [[ ! -f "$BUILD_DIR/glphIcon1024.png" || scripts/make-icon.swift -nt "$BUILD_DIR/glphIcon1024.png" ]]; then
    xcrun swift -module-cache-path "$BUILD_DIR/module-cache" scripts/make-icon.swift "$BUILD_DIR/glphIcon1024.png"
fi
mkdir -p "$BUILD_DIR/glph.iconset"
for SIZE in 16 32 128 256 512; do
    sips -z "$SIZE" "$SIZE" "$BUILD_DIR/glphIcon1024.png" --out "$BUILD_DIR/glph.iconset/icon_${SIZE}x${SIZE}.png" >/dev/null
    DOUBLE_SIZE=$((SIZE * 2))
    sips -z "$DOUBLE_SIZE" "$DOUBLE_SIZE" "$BUILD_DIR/glphIcon1024.png" --out "$BUILD_DIR/glph.iconset/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done
if ! iconutil -c icns "$BUILD_DIR/glph.iconset" -o "$APP_DIR/Contents/Resources/glph.icns" 2>"$BUILD_DIR/icon-build.log"; then
    # iconutil can fail when its image service is sandboxed; modern ICNS embeds PNGs.
    python3 - "$BUILD_DIR/glph.iconset" "$APP_DIR/Contents/Resources/glph.icns" <<'PY'
import pathlib, struct, sys
root = pathlib.Path(sys.argv[1])
chunks = []
for kind, name in [('icp4','icon_16x16.png'), ('icp5','icon_32x32.png'), ('icp6','icon_32x32@2x.png'), ('ic07','icon_128x128.png'), ('ic08','icon_256x256.png'), ('ic09','icon_512x512.png'), ('ic10','icon_512x512@2x.png')]:
    data = (root / name).read_bytes()
    chunks.append(kind.encode() + struct.pack('>I', len(data) + 8) + data)
payload = b''.join(chunks)
pathlib.Path(sys.argv[2]).write_bytes(b'icns' + struct.pack('>I', len(payload) + 8) + payload)
PY
fi
SIGN_IDENTITY="${GLPH_SIGN_IDENTITY:--}"
SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
    SIGN_ARGS+=(--options runtime --timestamp)
fi
codesign "${SIGN_ARGS[@]}" "$SAVER_DIR"
mkdir -p "$APP_DIR/Contents/Resources/glph.saver"
ditto "$SAVER_DIR" "$APP_DIR/Contents/Resources/glph.saver"
codesign "${SIGN_ARGS[@]}" "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
print "Built: $APP_DIR"
print "Built: $SAVER_DIR"
