#!/usr/bin/env bash
# Build Cadence.app via SwiftPM. Prints the bundle path as the last line of output.
#
#   CONFIG=Debug scripts/build.sh      Debug build (default: Release)
#   SIGN_IDENTITY="Name" scripts/build.sh   sign with that identity ("-" = ad-hoc); see scripts/sign-identity.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RAW_CONFIG="${CONFIG:-Release}"
case "${RAW_CONFIG}" in
  Debug|debug)
    CONFIG="Debug"
    SWIFT_CONFIG="debug"
    ;;
  Release|release)
    CONFIG="Release"
    SWIFT_CONFIG="release"
    ;;
  *)
    echo "error: unsupported CONFIG '$RAW_CONFIG' (expected Release or Debug)" >&2
    exit 1
    ;;
esac

cd "$ROOT"

"$ROOT/scripts/fetch-vendor.sh" >&2
[[ -f Resources/InputIcon.pdf ]] || swift scripts/make-icon.swift Resources/InputIcon.pdf >&2
[[ -f Resources/AppIcon.icns ]] || swift scripts/make-app-icon.swift Resources/AppIcon.icns >&2

# A stable identity keeps the microphone permission across rebuilds (scripts/setup-signing.sh).
export SIGN_IDENTITY="$("$ROOT/scripts/sign-identity.sh")"
echo "signing with: $SIGN_IDENTITY" >&2

"$ROOT/scripts/swift-env.sh" swift build -c "$SWIFT_CONFIG" >&2
BIN_DIR="$("$ROOT/scripts/swift-env.sh" swift build --show-bin-path -c "$SWIFT_CONFIG")"

APP="$ROOT/build/$CONFIG/Cadence.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' >"$APP/Contents/PkgInfo"
cp "$BIN_DIR/Cadence" "$APP/Contents/MacOS/Cadence"
chmod +x "$APP/Contents/MacOS/Cadence"

rsync -a --exclude='Info.plist' --exclude='*.entitlements' "$ROOT/Resources/" "$APP/Contents/Resources/"

shopt -s nullglob
for bundle in "$BIN_DIR"/*.bundle; do
  cp -R "$bundle" "$APP/Contents/Resources/"
done
shopt -u nullglob

# Supply prebuilt MLX Metal shader library when built without Xcode's `metal` compiler.
# mlx-swift Cmlx resolves `../Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib`
# relative to `Contents/MacOS/Cadence` (and via SwiftPM bundle lookup).
MLX_BUNDLE="$APP/Contents/Resources/mlx-swift_Cmlx.bundle"
MLX_METALLIB="$MLX_BUNDLE/Contents/Resources/default.metallib"
if [[ ! -f "$MLX_METALLIB" ]]; then
  if [[ ! -f "$ROOT/vendor/mlx/mlx.metallib" ]]; then
    echo "error: vendor/mlx/mlx.metallib is missing; run scripts/fetch-vendor.sh" >&2
    exit 1
  fi
  mkdir -p "$MLX_BUNDLE/Contents/Resources"
  cat >"$MLX_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleIdentifier</key>
  <string>com.ml-explore.mlx-swift.Cmlx</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>mlx-swift_Cmlx</string>
  <key>CFBundlePackageType</key>
  <string>BNDL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.32.5</string>
  <key>CFBundleVersion</key>
  <string>1</string>
</dict>
</plist>
PLIST
  cp "$ROOT/vendor/mlx/mlx.metallib" "$MLX_METALLIB"
fi

"$ROOT/scripts/bundle-rime.sh" "$APP" >&2

[[ -f "$MLX_METALLIB" ]] || { echo "error: bundled MLX default.metallib is missing" >&2; exit 1; }

echo "$APP"
