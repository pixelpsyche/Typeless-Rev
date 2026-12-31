#!/usr/bin/env bash
# Build and install Cadence into ~/Library/Input Methods, then register and
# enable its input source. It does not switch your current input source.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$("$ROOT/scripts/build.sh" | tail -1)"
DEST="$HOME/Library/Input Methods"

# A running copy keeps old code loaded; macOS relaunches the new one on demand.
pkill -x Cadence 2>/dev/null || true
pkill -x Typeless-Rev 2>/dev/null || true

# Disable any legacy Typeless-Rev input sources if still registered.
"$APP/Contents/MacOS/Cadence" --disable-legacy

mkdir -p "$DEST"
rm -rf "$DEST/Cadence.app"
ditto "$APP" "$DEST/Cadence.app"
"$DEST/Cadence.app/Contents/MacOS/Cadence" --register

# macOS relaunches an active input method as soon as it is killed, so the kill above can bring
# the old binary straight back before the copy lands. Kill again now that the new one is in place.
pkill -x Cadence 2>/dev/null || true

echo
echo "Installed. Cadence starts in English; press the 中/英 key (Caps Lock) to switch to Chinese pinyin."
echo "It is listed under System Settings > Keyboard > Input Sources > English. If it is missing,"
echo "add it there, or log out and back in once."
