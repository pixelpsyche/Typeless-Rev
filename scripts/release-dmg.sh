#!/usr/bin/env bash
# Build, Developer ID + Hardened Runtime sign, package (ULFO DMG), and optionally
# Apple-notarize + staple + Gatekeeper-verify a release build of Cadence.
#
# Usage:
#   scripts/release-dmg.sh [--notarize macdrive-notary] [--out build/Release]
#                          [--app /path/to/Cadence.app] [--skip-selftest]
#
# Outputs in <out>:
#   Cadence.app
#   Cadence-<version>.dmg
#   Cadence-<version>.dmg.sha256
#   Cadence.dmg
#   Cadence.dmg.sha256
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/Release"
NOTARY_PROFILE=""
PREBUILT_APP=""
SKIP_SELFTEST=0
IDENTITY_NAME="${CADENCE_SIGN_IDENTITY:-Developer ID Application: Pixel Psyche LLC (3K364SBQT3)}"
EXPECTED_TEAM_ID="${CADENCE_TEAM_ID:-3K364SBQT3}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --notarize)
      [[ $# -ge 2 ]] || die "--notarize requires a notarytool keychain profile"
      NOTARY_PROFILE="$2"
      shift
      ;;
    --out)
      [[ $# -ge 2 ]] || die "--out requires a directory"
      OUT="$2"
      shift
      ;;
    --app)
      [[ $# -ge 2 ]] || die "--app requires a path to Cadence.app"
      PREBUILT_APP="$2"
      shift
      ;;
    --skip-selftest)
      SKIP_SELFTEST=1
      ;;
    -h|--help)
      sed -n '2,15p' "$0"
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
  shift
done

SIGN="$(security find-identity -v -p codesigning | awk -v name="$IDENTITY_NAME" 'index($0, name) {print $2; exit}')"
[[ -n "$SIGN" ]] || die "signing identity not found in keychain: $IDENTITY_NAME"

mkdir -p "$OUT"
STAGE="$(mktemp -d /tmp/cadence-release.XXXXXX)"
LSREG="/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister"
MOUNTED_DIR=""
cleanup() {
  if [[ -n "$MOUNTED_DIR" && -d "$MOUNTED_DIR" ]]; then
    hdiutil detach "$MOUNTED_DIR" -quiet 2>/dev/null || hdiutil detach "$MOUNTED_DIR" -force -quiet 2>/dev/null || true
  fi
  [[ -d "$STAGE/Cadence.app" ]] && "$LSREG" -u "$STAGE/Cadence.app" >/dev/null 2>&1 || true
  [[ -d "$STAGE/payload/Cadence.app" ]] && "$LSREG" -u "$STAGE/payload/Cadence.app" >/dev/null 2>&1 || true
  rm -rf "$STAGE"
}
trap cleanup EXIT

echo "== [1/5] build / stage Cadence.app (Developer ID + Hardened Runtime)"
echo "   identity: $IDENTITY_NAME ($SIGN)"

APP="$STAGE/Cadence.app"
if [[ -n "$PREBUILT_APP" ]]; then
  [[ -d "$PREBUILT_APP" ]] || die "app bundle not found: $PREBUILT_APP"
  ditto "$PREBUILT_APP" "$APP"
  SIGN_IDENTITY="$SIGN" HARDENED_RUNTIME=1 "$ROOT/scripts/bundle-rime.sh" "$APP"
else
  BUILT_APP="$(CONFIG=Release SIGN_IDENTITY="$SIGN" HARDENED_RUNTIME=1 "$ROOT/scripts/build.sh" | tail -1)"
  [[ -d "$BUILT_APP" ]] || die "build.sh did not produce Cadence.app"
  ditto "$BUILT_APP" "$APP"
fi

VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")"
BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")"
echo "   bundle:   Cadence ${VERSION} (${BUNDLE_ID})"

echo "== [2/5] verify code signature, Hardened Runtime, timestamp & team ID"
codesign --verify --deep --strict --verbose=2 "$APP"
for bin in \
  "$APP" \
  "$APP/Contents/Frameworks/librime.1.dylib" \
  "$APP/Contents/Frameworks/rime-plugins/"*.dylib \
  "$APP/Contents/Resources/mlx-swift_Cmlx.bundle"; do
  [[ -e "$bin" ]] || continue
  info="$(codesign -dvv "$bin" 2>&1)"
  grep -q 'flags=0x10000(runtime)' <<<"$info" || die "missing Hardened Runtime flag on $bin"
  grep -q '^Timestamp=' <<<"$info" || die "missing Apple secure timestamp on $bin"
  grep -q "TeamIdentifier=${EXPECTED_TEAM_ID}" <<<"$info" || die "unexpected TeamIdentifier on $bin"
done

# Verify audio-input entitlement is sealed into the Hardened Runtime app.
entitlements_out="$(codesign -d --entitlements - "$APP" 2>&1 || true)"
grep -q 'com.apple.security.device.audio-input' <<<"$entitlements_out" \
  || die "missing com.apple.security.device.audio-input entitlement on $APP"

if [[ "$SKIP_SELFTEST" -eq 0 ]]; then
  echo "== [3/5] smoke-test Hardened Runtime Cadence.app"
  "$APP/Contents/MacOS/Cadence" --selftest
  "$APP/Contents/MacOS/Cadence" --selftest-ui
else
  echo "== [3/5] skipping self-tests (--skip-selftest)"
fi

# Keep signed .app copy in OUT for direct inspection / MLX self-tests.
rm -rf "$OUT/Cadence.app"
ditto "$APP" "$OUT/Cadence.app"

echo "== [4/5] create & sign ULFO DMG"
PAYLOAD="$STAGE/payload"
mkdir -p "$PAYLOAD"
ditto "$APP" "$PAYLOAD/Cadence.app"

cat >"$PAYLOAD/Install Cadence.command" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_APP="$SCRIPT_DIR/Cadence.app"
DEST_DIR="$HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/Cadence.app"

if [[ ! -d "$SRC_APP" ]]; then
  echo "error: Cadence.app not found next to this installer." >&2
  exit 1
fi

echo "Installing Cadence to $DEST_APP ..."
pkill -x Cadence 2>/dev/null || true
pkill -x Typeless-Rev 2>/dev/null || true

mkdir -p "$DEST_DIR"
rm -rf "$DEST_APP"
ditto "$SRC_APP" "$DEST_APP"

"$DEST_APP/Contents/MacOS/Cadence" --disable-legacy >/dev/null 2>&1 || true
"$DEST_APP/Contents/MacOS/Cadence" --register

# Ensure macOS reloads the freshly installed binary if Cadence was already active.
pkill -x Cadence 2>/dev/null || true

echo
echo "Cadence has been installed and registered."
echo "1. Pick Cadence in the macOS Input Source menu bar dropdown (or add it in"
echo "   System Settings > Keyboard > Input Sources > English)."
echo "2. Open Cadence Settings from the Input Source menu to configure typing, voice, and updates."
echo
read -r -p "Press Return to close..." _
EOF
chmod +x "$PAYLOAD/Install Cadence.command"
codesign --force --sign "$SIGN" --timestamp "$PAYLOAD/Install Cadence.command"

cat >"$PAYLOAD/README.txt" <<EOF
Cadence ${VERSION} (macOS 26+ · Apple Silicon · Signed & Notarized)

Install:
  Option A (Recommended): Double-click "Install Cadence.command" to install
  Cadence.app into ~/Library/Input Methods and register the input source.

  Option B (Manual): Copy Cadence.app into ~/Library/Input Methods, then run:
    ~/Library/Input\ Methods/Cadence.app/Contents/MacOS/Cadence --register

After installing:
  - Select "Cadence" in macOS's Input Source menu (or add it in
    System Settings > Keyboard > Input Sources > English).
  - Open Cadence Settings directly from the Input Source menu.
  - Future updates install automatically from Settings > About.
EOF

if [[ -f "$APP/Contents/Resources/AppIcon.icns" ]]; then
  cp -X "$APP/Contents/Resources/AppIcon.icns" "$PAYLOAD/.VolumeIcon.icns"
fi

RW_DMG="$STAGE/Cadence-rw.dmg"
hdiutil create -volname "Cadence ${VERSION}" -srcfolder "$PAYLOAD" -fs HFS+ -format UDRW -ov "$RW_DMG" >/dev/null
if [[ -f "$PAYLOAD/.VolumeIcon.icns" ]] && command -v SetFile >/dev/null 2>&1; then
  MOUNTED_DIR="$STAGE/mnt-icon"
  mkdir -p "$MOUNTED_DIR"
  hdiutil attach "$RW_DMG" -mountpoint "$MOUNTED_DIR" -nobrowse -noautoopen -quiet
  SetFile -a C "$MOUNTED_DIR" || true
  hdiutil detach "$MOUNTED_DIR" -quiet
  MOUNTED_DIR=""
fi

VER_DMG="$OUT/Cadence-${VERSION}.dmg"
ALIAS_DMG="$OUT/Cadence.dmg"
rm -f "$VER_DMG" "$ALIAS_DMG" "${VER_DMG}.sha256" "${ALIAS_DMG}.sha256"
hdiutil convert "$RW_DMG" -format ULFO -o "$VER_DMG" >/dev/null
codesign --force --sign "$SIGN" --timestamp "$VER_DMG"
codesign --verify --verbose=2 "$VER_DMG"
hdiutil verify "$VER_DMG" >/dev/null

if [[ -n "$NOTARY_PROFILE" ]]; then
  echo "== [5/5] Apple Notarization (--keychain-profile $NOTARY_PROFILE)"
  xcrun notarytool submit "$VER_DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$VER_DMG"
  xcrun stapler validate "$VER_DMG"

  MOUNTED_DIR="$STAGE/mnt-verify"
  mkdir -p "$MOUNTED_DIR"
  hdiutil attach "$VER_DMG" -mountpoint "$MOUNTED_DIR" -nobrowse -noautoopen -readonly -quiet
  codesign --verify --deep --strict "$MOUNTED_DIR/Cadence.app"
  spctl -a -vvv -t exec "$MOUNTED_DIR/Cadence.app"
  hdiutil detach "$MOUNTED_DIR" -quiet
  MOUNTED_DIR=""
  spctl -a -vvv -t open --context context:primary-signature "$VER_DMG"
else
  echo "== [5/5] skipping notarization (pass --notarize <profile> to notarize)"
fi

cp -X "$VER_DMG" "$ALIAS_DMG"
(cd "$OUT" && shasum -a 256 "Cadence-${VERSION}.dmg" >"Cadence-${VERSION}.dmg.sha256")
(cd "$OUT" && shasum -a 256 "Cadence.dmg" >"Cadence.dmg.sha256")

echo "== DONE =="
ls -lh "$VER_DMG" "$ALIAS_DMG"
cat "${VER_DMG}.sha256"
cat "${ALIAS_DMG}.sha256"
