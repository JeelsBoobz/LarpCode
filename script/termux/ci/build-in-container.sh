#!/data/data/com.termux/files/usr/bin/bash
# Runs INSIDE termux/termux-docker:aarch64.
#
# Mounts:
#   /workspace  the LarpCode checkout (read-only for the `system` user)
#   /out        writable handoff directory for the artifact
#
# Prepares a bionic toolchain (pinned bun-termux), copies the checkout into
# $HOME because /workspace is not writable, and calls script/termux/build.sh.

set -euo pipefail

if [ -f /out/build-env.sh ]; then
  # shellcheck disable=SC1091
  . /out/build-env.sh
fi
OPENCODE_VERSION="${OPENCODE_VERSION:-}"
TERMUX_WEB_UI="${TERMUX_WEB_UI:-0}"
export OPENCODE_VERSION TERMUX_WEB_UI

echo "=== environment ==="
id || true
echo "HOME=$HOME PREFIX=${PREFIX:-unset}"
echo "OPENCODE_VERSION=${OPENCODE_VERSION:-<from VERSION>}"

[ -w /out ] || {
  echo "/out is not writable" >&2
  exit 1
}

WORKSPACE_VERSION="$(tr -d '[:space:]' < /workspace/VERSION)"
if [ -z "$OPENCODE_VERSION" ]; then
  OPENCODE_VERSION="$WORKSPACE_VERSION"
  export OPENCODE_VERSION
fi
[ "$OPENCODE_VERSION" = "$WORKSPACE_VERSION" ] || {
  echo "requested $OPENCODE_VERSION but the checkout is $WORKSPACE_VERSION" >&2
  exit 1
}

echo "=== packages ==="
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
echo "deb https://packages.termux.dev/apt/termux-main stable main" > "$PREFIX/etc/apt/sources.list"
apt update -y
apt install -y curl dpkg git python file coreutils

# Read the pins only after python is available: the image ships without it.
BUN_TERMUX_VERSION="$(python3 -c 'import json;print(json.load(open("/workspace/termux.json"))["bunTermux"])')"

echo "=== bun-termux $BUN_TERMUX_VERSION ==="
DEB="bun_${BUN_TERMUX_VERSION}_aarch64.deb"
TMP_DEB="$(mktemp)"
curl -fsSL -o "$TMP_DEB" \
  "https://github.com/bd-loser/bun-termux/releases/download/v${BUN_TERMUX_VERSION}/${DEB}"
dpkg -i "$TMP_DEB"
rm -f "$TMP_DEB"
INSTALLED="$(bun --version)"
[ "$INSTALLED" = "${BUN_TERMUX_VERSION%%-patched}" ] || {
  echo "expected bun $BUN_TERMUX_VERSION, got $INSTALLED" >&2
  exit 1
}

echo "=== checkout -> \$HOME (workspace is read-only) ==="
SRC="$HOME/larpcode"
rm -rf "$SRC"
mkdir -p "$SRC"
cp -a /workspace/. "$SRC"/
rm -rf "$SRC/.git"

echo "=== build ==="
cd "$SRC"
OUT=/out bash script/termux/build.sh

chmod 0755 /out/larpcode-android-arm64
echo "=== artifact ==="
ls -l /out/larpcode-android-arm64
