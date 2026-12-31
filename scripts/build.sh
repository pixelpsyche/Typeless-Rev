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

rsync -a --exclude='Info.plist' "$ROOT/Resources/" "$APP/Contents/Resources/"

shopt -s nullglob
for bundle in "$BIN_DIR"/*.bundle; do
  cp -R "$bundle" "$APP/Contents/Resources/"
done
shopt -u nullglob

"$ROOT/scripts/bundle-rime.sh" "$APP" >&2

echo "$APP"
