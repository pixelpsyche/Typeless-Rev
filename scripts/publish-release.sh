#!/usr/bin/env bash
# Publish an Apple-notarized Cadence DMG release to GitHub Releases (`gh release create`).
#
# Usage:
#   scripts/publish-release.sh [--build --notarize macdrive-notary] [--out build/Release] [--notes-file path.md]
#
# Uploads:
#   Cadence-<version>.dmg
#   Cadence-<version>.dmg.sha256
#   Cadence.dmg
#   Cadence.dmg.sha256
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/Release"
DO_BUILD=0
NOTARY_PROFILE="macdrive-notary"
NOTES_FILE=""
REPO="${CADENCE_GITHUB_REPO:-pixelpsyche/Typeless-Rev}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --build)
      DO_BUILD=1
      ;;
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
    --notes-file)
      [[ $# -ge 2 ]] || die "--notes-file requires a path"
      NOTES_FILE="$2"
      shift
      ;;
    --repo)
      [[ $# -ge 2 ]] || die "--repo requires owner/name"
      REPO="$2"
      shift
      ;;
    -h|--help)
      sed -n '2,13p' "$0"
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
  shift
done

VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$ROOT/Resources/Info.plist")"
TAG="v${VERSION}"

if [[ "$DO_BUILD" -eq 1 ]]; then
  "$ROOT/scripts/release-dmg.sh" --notarize "$NOTARY_PROFILE" --out "$OUT"
fi

VER_DMG="$OUT/Cadence-${VERSION}.dmg"
VER_SHA="$OUT/Cadence-${VERSION}.dmg.sha256"
ALIAS_DMG="$OUT/Cadence.dmg"
ALIAS_SHA="$OUT/Cadence.dmg.sha256"

for f in "$VER_DMG" "$VER_SHA" "$ALIAS_DMG" "$ALIAS_SHA"; do
  [[ -f "$f" ]] || die "missing release asset: $f (run scripts/release-dmg.sh --notarize $NOTARY_PROFILE first)"
done

echo "== verifying notarization staple & SHA-256 sidecars"
xcrun stapler validate "$VER_DMG"
xcrun stapler validate "$ALIAS_DMG"
(cd "$OUT" && shasum -a 256 -c "Cadence-${VERSION}.dmg.sha256")
(cd "$OUT" && shasum -a 256 -c "Cadence.dmg.sha256")

gh auth status >/dev/null 2>&1 || die "gh CLI is not authenticated"

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  echo "== updating existing GitHub release $TAG on $REPO"
  gh release upload "$TAG" "$VER_DMG" "$VER_SHA" "$ALIAS_DMG" "$ALIAS_SHA" --repo "$REPO" --clobber
else
  echo "== creating GitHub release $TAG on $REPO"
  args=(
    release create "$TAG"
    "$VER_DMG" "$VER_SHA" "$ALIAS_DMG" "$ALIAS_SHA"
    --repo "$REPO"
    --title "Cadence ${VERSION}"
  )
  if [[ -n "$NOTES_FILE" ]]; then
    args+=(--notes-file "$NOTES_FILE")
  else
    args+=(--generate-notes)
  fi
  gh "${args[@]}"
fi

gh release view "$TAG" --repo "$REPO"
