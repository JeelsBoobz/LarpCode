#!/data/data/com.termux/files/usr/bin/bash
# Rebuilds and reinstalls LarpCode from this checkout, on the device.
#
# usage:
#   bash script/termux/rebuild.sh            # build from the current tree
#   bash script/termux/rebuild.sh --pull     # git pull first
#
# CI uses script/termux/build.sh directly; this is the local wrapper that also
# installs the result.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

if [ "${1:-}" = "--pull" ]; then
  echo "== git pull =="
  git pull --ff-only
fi

echo "== build =="
OUT="$ROOT/dist/termux" bash "$ROOT/script/termux/build.sh"

echo "== install =="
bash "$ROOT/script/termux/install.sh" --binary "$ROOT/dist/termux/larpcode-android-arm64"

echo
echo "rebuild complete: $($PREFIX/bin/larpcode --version)"
