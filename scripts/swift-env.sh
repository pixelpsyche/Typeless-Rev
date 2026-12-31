#!/usr/bin/env bash
# Configures SWIFTPM_CUSTOM_LIBS_DIR on hosts where CommandLineTools has stale
# .private.swiftinterface files inside ManifestAPI / PluginAPI alongside newer dylibs.
# On CommandLineTools-only hosts without `xcrun metal`, also selects `--build-system native`
# for `swift build` / `swift test` / `swift run` so SwiftPM skips compiling `.metal` shaders
# (which `scripts/build.sh` supplies from the matching vendored `mlx.metallib`).
# Safe to source (`source scripts/swift-env.sh`) or execute (`scripts/swift-env.sh swift test`).
set -euo pipefail

_cadence_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
_clt_pm="/Library/Developer/CommandLineTools/usr/lib/swift/pm"

if [[ -d "$_clt_pm/ManifestAPI" ]] \
  && [[ "$(xcode-select -p 2>/dev/null || true)" == "/Library/Developer/CommandLineTools" ]] \
  && { ls "$_clt_pm/ManifestAPI"/PackageDescription.swiftmodule/*.private.swiftinterface >/dev/null 2>&1 \
    || ls "$_clt_pm/PluginAPI"/PackagePlugin.swiftmodule/*.private.swiftinterface >/dev/null 2>&1; }; then
  _libs_dir="$_cadence_root/build/swiftpm-libs"
  if [[ ! -f "$_libs_dir/ManifestAPI/libPackageDescription.dylib" ]] \
    || [[ ! -d "$_libs_dir/PluginAPI" ]] \
    || [[ -L "$_libs_dir/PluginAPI" ]] \
    || [[ "$_clt_pm/ManifestAPI/libPackageDescription.dylib" -nt "$_libs_dir/ManifestAPI/libPackageDescription.dylib" ]]; then
    rm -rf "$_libs_dir"
    mkdir -p "$_libs_dir"
    cp -R "$_clt_pm/ManifestAPI" "$_libs_dir/ManifestAPI"
    if [[ -d "$_clt_pm/PluginAPI" ]]; then
      cp -R "$_clt_pm/PluginAPI" "$_libs_dir/PluginAPI"
    fi
    find "$_libs_dir" -name '*.private.swiftinterface' -delete
  fi
  export SWIFTPM_CUSTOM_LIBS_DIR="$_libs_dir"
fi

if [[ "${BASH_SOURCE[0]}" == "${0}" && $# -gt 0 ]]; then
  if [[ "$1" == "swift" && $# -ge 2 ]] && [[ "$2" == "build" || "$2" == "test" || "$2" == "run" ]]; then
    _has_build_system=0
    for _arg in "$@"; do
      if [[ "$_arg" == "--build-system" || "$_arg" == --build-system=* ]]; then
        _has_build_system=1
        break
      fi
    done
    if [[ $_has_build_system -eq 0 ]] && ! xcrun -f metal >/dev/null 2>&1; then
      _cmd="$1"
      _sub="$2"
      shift 2
      _extra=(--build-system native)
      _clt_fw="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
      if [[ "$_sub" == "test" && -d "$_clt_fw/Testing.framework" ]]; then
        _extra+=(
          -Xswiftc "-F$_clt_fw"
          -Xlinker "-F$_clt_fw"
          -Xlinker -rpath -Xlinker "$_clt_fw"
        )
      fi
      exec "$_cmd" "$_sub" "${_extra[@]}" "$@"
    fi
  fi
  exec "$@"
fi
