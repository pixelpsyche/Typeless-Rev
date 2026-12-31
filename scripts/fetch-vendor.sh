#!/usr/bin/env bash
# Fetch the pinned third-party inputs into vendor/ (gitignored). Idempotent.
#   vendor/librime/dist   prebuilt librime (universal), headers, rime_deployer
#   vendor/rime-data-src/ Rime schemas/dictionaries (prelude, essay, rime-ice)
#   vendor/rime-predict/  predict.db, the next-word suggestions for librime-predict
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/vendor"
LIBRIME_TAG="1.17.0"
LIBRIME_ASSET="rime-33e7814-macOS-universal.tar.bz2"
PREDICT_TAG="data-1.0"

RIME_DATA_REPOS=(
  "rime-prelude 082425e"
  "rime-essay 054920d"
)

RIME_ICE_COMMIT="a324536f15d62f0f46315c4ee93f58d01d294342"
RIME_ICE_PATHS=(
  "cn_dicts/8105.dict.yaml"
  "cn_dicts/base.dict.yaml"
  "cn_dicts/ext.dict.yaml"
  "en_dicts/en.dict.yaml"
  "en_dicts/en_ext.dict.yaml"
  "en_dicts/cn_en.txt"
)

mkdir -p "$VENDOR"

if [[ ! -f "$VENDOR/librime/dist/lib/librime.1.dylib" ]]; then
  echo "==> librime $LIBRIME_TAG"
  tmp="$(mktemp -d)"
  gh release download "$LIBRIME_TAG" --repo rime/librime -p "$LIBRIME_ASSET" -D "$tmp"
  mkdir -p "$VENDOR/librime"
  tar -xjf "$tmp/$LIBRIME_ASSET" -C "$VENDOR/librime"
  rm -rf "$tmp"
fi

for entry in "${RIME_DATA_REPOS[@]}"; do
  read -r repo commit <<<"$entry"
  dest="$VENDOR/rime-data-src/$repo"
  if [[ ! -d "$dest/.git" ]]; then
    echo "==> $repo @ $commit"
    mkdir -p "$VENDOR/rime-data-src"
    git -c http.version=HTTP/1.1 clone -q "https://github.com/rime/$repo.git" "$dest"
  fi
  git -C "$dest" checkout -q "$commit"
done

ICE_DIR="$VENDOR/rime-data-src/rime-ice"
ICE_BASE_URL="https://raw.githubusercontent.com/iDvel/rime-ice/$RIME_ICE_COMMIT"
ICE_STAMP="$ICE_DIR/.commit"
if [[ ! -f "$ICE_STAMP" || "$(cat "$ICE_STAMP" 2>/dev/null || true)" != "$RIME_ICE_COMMIT" ]]; then
  echo "==> rime-ice @ ${RIME_ICE_COMMIT:0:7} (raw files)"
  for rel in "${RIME_ICE_PATHS[@]}"; do
    dest="$ICE_DIR/$rel"
    mkdir -p "$(dirname "$dest")"
    if [[ ! -s "$dest" ]]; then
      tmp="$dest.part.$$"
      curl -fsSL --retry 3 --retry-delay 1 "$ICE_BASE_URL/$rel" -o "$tmp"
      mv "$tmp" "$dest"
    fi
  done
  printf '%s\n' "$RIME_ICE_COMMIT" >"$ICE_STAMP"
fi

if [[ ! -f "$VENDOR/rime-predict/predict.db" ]]; then
  echo "==> librime-predict data $PREDICT_TAG"
  mkdir -p "$VENDOR/rime-predict"
  gh release download "$PREDICT_TAG" --repo rime/librime-predict -p predict.db -D "$VENDOR/rime-predict"
fi

echo "vendor ready: $(grep -m1 '^librime ' "$VENDOR/librime/version-info.txt") (release $LIBRIME_TAG)"
