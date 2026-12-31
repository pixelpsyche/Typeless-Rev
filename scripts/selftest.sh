#!/usr/bin/env bash
# Run the Swift Testing suite, build Cadence.app, and run headless self-tests.
#
#   SPEECH=1 scripts/selftest.sh    also run the speech pipeline self-test (downloads speech models on first run)
#   MLX=1    scripts/selftest.sh    also run the local MLX GPU refinement self-test (downloads qwen3-0.6b on first run)
#   AGENT=1  scripts/selftest.sh    also live-check local CLI agents (claude / codex / agy)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LOG="$ROOT/build/unit-tests.log"
mkdir -p "$ROOT/build"

echo "==> unit tests"
cd "$ROOT"
if "$ROOT/scripts/swift-env.sh" swift test >"$LOG" 2>&1; then
  grep -E 'Test run with [0-9]+ tests' "$LOG" | tail -1 || tail -5 "$LOG"
else
  tail -40 "$LOG" >&2
  echo "error: unit tests failed; full log: $LOG" >&2
  exit 1
fi

APP="$("$ROOT/scripts/build.sh" | tail -1)"

echo "==> librime self-test"
"$APP/Contents/MacOS/Cadence" --selftest

echo "==> menu bar and HUD self-test"
"$APP/Contents/MacOS/Cadence" --selftest-ui

if [[ "${SPEECH:-0}" == 1 ]]; then
  echo "==> speech self-test"
  "$APP/Contents/MacOS/Cadence" --selftest-speech
fi

if [[ "${MLX:-0}" == 1 ]]; then
  echo "==> local MLX self-test"
  "$APP/Contents/MacOS/Cadence" --selftest-mlx
fi

if [[ "${AGENT:-0}" == 1 ]]; then
  echo "==> agent CLI self-test"
  "$APP/Contents/MacOS/Cadence" --selftest-agent
fi
