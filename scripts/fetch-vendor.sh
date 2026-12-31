#!/usr/bin/env bash
# Fetch the pinned third-party inputs into vendor/ (gitignored). Idempotent.
#   vendor/librime/dist    prebuilt librime (universal), headers, rime_deployer
#   vendor/rime-data-src/  Rime schemas/dictionaries/lua filters (prelude, rime-ice)
#   vendor/rime-predict/   predict-zhs.db, Simplified Chinese next-word prediction
#   vendor/rime-octagram/  zh-hans-t-essay-bgw.gram, Simplified Chinese word bigram LM
#   vendor/mlx/            prebuilt mlx.metallib matching mlx-swift's vendored mlx version
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/vendor"
LIBRIME_TAG="1.17.0"
LIBRIME_ASSET="rime-33e7814-macOS-universal.tar.bz2"
PREDICT_REPO="kenspc/rime-predict-zh"
PREDICT_TAG="v1.1.0"
PREDICT_ASSET="predict-zhs.db"

OCTAGRAM_COMMIT="f8ce3b534733e489a8470a7c2adf5a154e8ea069"
OCTAGRAM_FILE="zh-hans-t-essay-bgw.gram"

# Matches mlx v0.32.5 vendored in mlx-swift 0.33.1 (Source/Cmlx/mlx/mlx/version.h).
MLX_METAL_VERSION="0.32.5-macosx_26_0_arm64"
MLX_METAL_URL="https://files.pythonhosted.org/packages/e7/a3/d8420d6f61fb704fd14be453eb1993baa01310155783c128739db3d7acd7/mlx_metal-0.32.5-py3-none-macosx_26_0_arm64.whl"
MLX_METAL_SHA256="b63657c86bcdce634536717b2415464da7b944ef09134cb96e90b3dc8ad043eb"

RIME_DATA_REPOS=(
  "rime-prelude 082425e"
)

RIME_ICE_COMMIT="a324536f15d62f0f46315c4ee93f58d01d294342"
RIME_ICE_PATHS=(
  "cn_dicts/8105.dict.yaml"
  "cn_dicts/base.dict.yaml"
  "en_dicts/en.dict.yaml"
  "en_dicts/en_ext.dict.yaml"
  "en_dicts/cn_en.txt"
  "lua/reduce_english_filter.lua"
  "lua/long_word_filter.lua"
  "lua/force_gc.lua"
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
ice_needs_fetch=0
if [[ ! -f "$ICE_STAMP" || "$(cat "$ICE_STAMP" 2>/dev/null || true)" != "$RIME_ICE_COMMIT" ]]; then
  ice_needs_fetch=1
else
  for rel in "${RIME_ICE_PATHS[@]}"; do
    if [[ ! -s "$ICE_DIR/$rel" ]]; then
      ice_needs_fetch=1
      break
    fi
  done
fi
if [[ $ice_needs_fetch -eq 1 ]]; then
  echo "==> rime-ice @ ${RIME_ICE_COMMIT:0:7} (raw files)"
  for rel in "${RIME_ICE_PATHS[@]}"; do
    dest="$ICE_DIR/$rel"
    mkdir -p "$(dirname "$dest")"
    if [[ ! -s "$dest" || "$(cat "$ICE_STAMP" 2>/dev/null || true)" != "$RIME_ICE_COMMIT" ]]; then
      tmp="$dest.part.$$"
      curl -fsSL --retry 3 --retry-delay 1 "$ICE_BASE_URL/$rel" -o "$tmp"
      mv "$tmp" "$dest"
    fi
  done
  printf '%s\n' "$RIME_ICE_COMMIT" >"$ICE_STAMP"
fi

PREDICT_DIR="$VENDOR/rime-predict"
PREDICT_STAMP="$PREDICT_DIR/.version"
if [[ ! -s "$PREDICT_DIR/$PREDICT_ASSET" || "$(cat "$PREDICT_STAMP" 2>/dev/null || true)" != "$PREDICT_REPO@$PREDICT_TAG" ]]; then
  echo "==> $PREDICT_REPO $PREDICT_TAG ($PREDICT_ASSET)"
  mkdir -p "$PREDICT_DIR"
  gh release download "$PREDICT_TAG" --repo "$PREDICT_REPO" -p "$PREDICT_ASSET" -D "$PREDICT_DIR" --clobber
  printf '%s\n' "$PREDICT_REPO@$PREDICT_TAG" >"$PREDICT_STAMP"
fi

OCTAGRAM_DIR="$VENDOR/rime-octagram"
OCTAGRAM_STAMP="$OCTAGRAM_DIR/.commit"
OCTAGRAM_URL="https://raw.githubusercontent.com/lotem/rime-octagram-data/$OCTAGRAM_COMMIT/$OCTAGRAM_FILE"
if [[ ! -s "$OCTAGRAM_DIR/$OCTAGRAM_FILE" || "$(cat "$OCTAGRAM_STAMP" 2>/dev/null || true)" != "$OCTAGRAM_COMMIT" ]]; then
  echo "==> rime-octagram-data @ ${OCTAGRAM_COMMIT:0:7} ($OCTAGRAM_FILE)"
  mkdir -p "$OCTAGRAM_DIR"
  tmp="$OCTAGRAM_DIR/$OCTAGRAM_FILE.part.$$"
  curl -fsSL --retry 3 --retry-delay 1 "$OCTAGRAM_URL" -o "$tmp"
  mv "$tmp" "$OCTAGRAM_DIR/$OCTAGRAM_FILE"
  printf '%s\n' "$OCTAGRAM_COMMIT" >"$OCTAGRAM_STAMP"
fi

MLX_STAMP="$VENDOR/mlx/.version"
if [[ ! -f "$VENDOR/mlx/mlx.metallib" || "$(cat "$MLX_STAMP" 2>/dev/null || true)" != "$MLX_METAL_VERSION" ]]; then
  echo "==> mlx-metal $MLX_METAL_VERSION (prebuilt mlx.metallib)"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  whl="$tmp/mlx_metal.whl"
  curl -fsSL --retry 3 --retry-delay 2 "$MLX_METAL_URL" -o "$whl"
  actual_sha="$(shasum -a 256 "$whl" | awk '{print $1}')"
  if [[ "$actual_sha" != "$MLX_METAL_SHA256" ]]; then
    echo "error: mlx-metal SHA-256 mismatch (expected $MLX_METAL_SHA256, got $actual_sha)" >&2
    exit 1
  fi
  mkdir -p "$VENDOR/mlx"
  unzip -p "$whl" "mlx/lib/mlx.metallib" >"$tmp/mlx.metallib"
  mv "$tmp/mlx.metallib" "$VENDOR/mlx/mlx.metallib"
  printf '%s\n' "$MLX_METAL_VERSION" >"$MLX_STAMP"
  rm -rf "$tmp"
  trap - EXIT
fi

echo "vendor ready: $(grep -m1 '^librime ' "$VENDOR/librime/version-info.txt") (release $LIBRIME_TAG), mlx-metal $MLX_METAL_VERSION"
