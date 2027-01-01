#!/usr/bin/env bash
# Embed librime and the Rime data set into the built app bundle, precompile
# dictionaries, sign nested binaries and the app bundle, and verify linkage.
#
#   Contents/Frameworks/librime.1.dylib        engine
#   Contents/Frameworks/rime-plugins/*.dylib   lua, octagram, predict
#   Contents/SharedSupport/rime/               schemas, rime-ice dicts/lua, octagram LM, predict.db
#   Contents/SharedSupport/rime/build/         dictionaries compiled at build time
#   Contents/SharedSupport/user-seed/          files copied to the user data dir on first run
#
# Usage: bundle-rime.sh /path/to/Cadence.app
set -euo pipefail

APP="${1:?usage: bundle-rime.sh <app bundle>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIBRIME="$ROOT/vendor/librime/dist"
SRC="$ROOT/vendor/rime-data-src"
ICE="$SRC/rime-ice"
PREDICT_DB="$ROOT/vendor/rime-predict/predict-zhs.db"
OCTAGRAM_GRAM="$ROOT/vendor/rime-octagram/zh-hans-t-essay-bgw.gram"
IDENTITY="${SIGN_IDENTITY:--}"
ENTITLEMENTS="$ROOT/Resources/Cadence.entitlements"

HARDENED="${HARDENED_RUNTIME:-0}"
if [[ "$IDENTITY" == "Developer ID Application:"* ]]; then
  HARDENED=1
fi

FRAMEWORKS="$APP/Contents/Frameworks"
SUPPORT="$APP/Contents/SharedSupport"
RIME_DATA="$SUPPORT/rime"

if [[ ! -f "$LIBRIME/lib/librime.1.dylib" \
   || ! -d "$SRC/rime-prelude" \
   || ! -f "$ICE/cn_dicts/base.dict.yaml" \
   || ! -f "$ICE/lua/reduce_english_filter.lua" \
   || ! -f "$PREDICT_DB" \
   || ! -f "$OCTAGRAM_GRAM" ]]; then
  echo "error: vendor/ is incomplete; run scripts/fetch-vendor.sh" >&2
  exit 1
fi

sign_nested() {
  if [[ "$HARDENED" == "1" ]]; then
    codesign --force --sign "$IDENTITY" --options runtime --timestamp "$@"
  else
    codesign --force --sign "$IDENTITY" --timestamp=none "$@"
  fi
}

sign_app() {
  if [[ "$HARDENED" == "1" ]]; then
    [[ -f "$ENTITLEMENTS" ]] || { echo "error: entitlements missing: $ENTITLEMENTS" >&2; exit 1; }
    codesign --force --sign "$IDENTITY" --options runtime --timestamp --entitlements "$ENTITLEMENTS" "$@"
  else
    codesign --force --sign "$IDENTITY" --timestamp=none "$@"
  fi
}

# Start from a clean slate so stale files never ship. Stray coverage dumps
# (*.profraw) dropped into the bundle by tools run from inside it would break signing.
rm -rf "$FRAMEWORKS" "$SUPPORT"
find "$APP" -name '*.profraw' -delete
mkdir -p "$FRAMEWORKS/rime-plugins" "$RIME_DATA/cn_dicts" "$RIME_DATA/en_dicts" "$RIME_DATA/lua" "$SUPPORT/user-seed"

# --- engine ------------------------------------------------------------------
cp -L "$LIBRIME/lib/librime.1.dylib" "$FRAMEWORKS/"
for plugin in "$LIBRIME"/lib/rime-plugins/*.dylib; do
  cp -L "$plugin" "$FRAMEWORKS/rime-plugins/"
  # Plugins link @rpath/librime.1.dylib; let them find it one directory up.
  install_name_tool -add_rpath "@loader_path/.." "$FRAMEWORKS/rime-plugins/$(basename "$plugin")" 2>/dev/null || true
done

# --- data --------------------------------------------------------------------
cp "$SRC"/rime-prelude/{default,key_bindings,punctuation,symbols}.yaml "$RIME_DATA/"
cp "$PREDICT_DB" "$RIME_DATA/predict.db"
cp "$OCTAGRAM_GRAM" "$RIME_DATA/zh-hans-t-essay-bgw.gram"

cp "$ICE"/cn_dicts/{8105,base}.dict.yaml "$RIME_DATA/cn_dicts/"
cp "$ICE"/en_dicts/{en,en_ext}.dict.yaml "$RIME_DATA/en_dicts/"
cp "$ICE/en_dicts/cn_en.txt" "$RIME_DATA/en_dicts/"
cp "$ICE"/lua/{reduce_english_filter,long_word_filter,force_gc}.lua "$RIME_DATA/lua/"

cp "$ROOT"/Data/rime/*.yaml "$RIME_DATA/"
cp "$ROOT"/Data/user-seed/* "$SUPPORT/user-seed/"

# --- prebuilt dictionaries (two-pass deploy) ---------------------------------
# Pass 1 deploys both cadence_pinyin and cadence_eng so cadence_eng.table.bin and
# cadence_eng.prism.bin are precompiled alongside cadence_pinyin.*.
# Pass 2 redeploys with the real user-seed default.custom.yaml (only cadence_pinyin).
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

cat >"$scratch/default.custom.yaml" <<'YAML'
patch:
  schema_list:
    - schema: cadence_pinyin
    - schema: cadence_eng
  menu/page_size: 7
  switcher/hotkeys: []
YAML

if ! DYLD_LIBRARY_PATH="$LIBRIME/lib" "$LIBRIME/bin/rime_deployer" \
  --build "$scratch" "$RIME_DATA" "$RIME_DATA/build" >"$scratch/deployer.log" 2>&1; then
  cat "$scratch/deployer.log" >&2
  echo "error: rime_deployer --build (pass 1) failed" >&2
  exit 1
fi

cp "$ROOT"/Data/user-seed/* "$scratch/"
if ! DYLD_LIBRARY_PATH="$LIBRIME/lib" "$LIBRIME/bin/rime_deployer" \
  --build "$scratch" "$RIME_DATA" "$RIME_DATA/build" >"$scratch/deployer.log" 2>&1; then
  cat "$scratch/deployer.log" >&2
  echo "error: rime_deployer --build (pass 2) failed" >&2
  exit 1
fi

# --- signing -----------------------------------------------------------------
# Ensure copied SwiftPM resource files are user-writable and strip stray extended
# attributes before signing so notarization & strict verification stay clean.
chmod -R u+w "$APP"
xattr -cr "$APP"

# Nested code first (structured resource bundles, plugins, librime), then the app bundle.
# Flat SwiftPM resource bundles without Info.plist are sealed automatically by signing $APP.
shopt -s nullglob
for bundle in "$APP/Contents/Resources"/*.bundle; do
  if [[ -f "$bundle/Contents/Info.plist" || -f "$bundle/Info.plist" ]]; then
    sign_nested "$bundle"
  fi
done
shopt -u nullglob
sign_nested "$FRAMEWORKS"/rime-plugins/*.dylib
sign_nested "$FRAMEWORKS/librime.1.dylib"
sign_app "$APP"

# --- checks ------------------------------------------------------------------
# Every dependency must resolve inside the bundle or the system.
bad=0
for lib in "$APP/Contents/MacOS/Cadence" "$FRAMEWORKS/librime.1.dylib" "$FRAMEWORKS"/rime-plugins/*.dylib; do
  while read -r dep; do
    case "$dep" in
      /usr/lib/* | /System/* | @rpath/* | @loader_path/* | @executable_path/*) ;;
      *) echo "error: $(basename "$lib") links $dep" >&2; bad=1 ;;
    esac
  done < <(otool -L "$lib" | grep -E '^[[:space:]]' | awk '{print $1}')
done

[[ -f "$RIME_DATA/predict.db" ]] || { echo "error: predict.db is missing" >&2; bad=1; }
[[ -f "$RIME_DATA/zh-hans-t-essay-bgw.gram" ]] || { echo "error: zh-hans-t-essay-bgw.gram is missing" >&2; bad=1; }
[[ -f "$RIME_DATA/en_dicts/cn_en.txt" ]] || { echo "error: en_dicts/cn_en.txt is missing" >&2; bad=1; }
for script in reduce_english_filter.lua long_word_filter.lua force_gc.lua; do
  [[ -f "$RIME_DATA/lua/$script" ]] || { echo "error: lua/$script is missing" >&2; bad=1; }
done
for expected in \
  default.yaml \
  cadence_pinyin.schema.yaml \
  cadence_pinyin.table.bin \
  cadence_pinyin.prism.bin \
  cadence_eng.table.bin \
  cadence_eng.prism.bin; do
  [[ -f "$RIME_DATA/build/$expected" ]] || { echo "error: prebuilt $expected is missing" >&2; bad=1; }
done

codesign --verify --deep --strict "$APP" 2>&1 || { echo "error: bundle signature does not verify" >&2; bad=1; }
if [[ "$HARDENED" == "1" ]]; then
  for bin in "$APP" "$FRAMEWORKS/librime.1.dylib" "$FRAMEWORKS"/rime-plugins/*.dylib; do
    info="$(codesign -dvv "$bin" 2>&1 || true)"
    grep -q 'flags=0x10000(runtime)' <<<"$info" || { echo "error: missing Hardened Runtime flag on $bin" >&2; bad=1; }
    grep -q '^Timestamp=' <<<"$info" || { echo "error: missing Apple secure timestamp on $bin" >&2; bad=1; }
  done
fi
[[ $bad -eq 0 ]] || exit 1

echo "signed with: $IDENTITY (hardened=$HARDENED)"
echo "bundled librime $(basename "$(readlink "$LIBRIME/lib/librime.dylib" 2>/dev/null || echo librime)") + rime-ice + octagram + predict-zhs into $(basename "$APP")"
