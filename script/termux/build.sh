#!/data/data/com.termux/files/usr/bin/bash
# Builds the LarpCode CLI for Android (bionic aarch64).
#
# Runs in two places, with the same steps:
#   - on the device, inside Termux
#   - inside termux/termux-docker:aarch64 on an arm64 CI runner
#
# It rewrites the workspace manifests to the @androidtui natives, installs
# dependencies with the bionic Bun launcher, and compiles the single-file
# binary. Nothing outside $OUT is modified except the checkout itself.
#
# env:
#   OUT                     artifact directory (default: dist/termux)
#   OPENCODE_VERSION        version stamped into the binary (default: VERSION)
#   TERMUX_WEB_UI=1         embed the web UI (adds ~25 MB, needs node)
#   BUN_BIN                 bun executable (default: bun on PATH)
#
# Produces: $OUT/larpcode-android-arm64

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

OUT="${OUT:-$ROOT/dist/termux}"
BUN_BIN="${BUN_BIN:-$(command -v bun || true)}"

fail() {
  echo "termux build: $*" >&2
  exit 1
}

[ -n "$BUN_BIN" ] || fail "bun not found. Install the bionic runtime:
  curl -fsSL https://raw.githubusercontent.com/bd-loser/bun-termux/main/scripts/install.sh | bash"
[ -n "${PREFIX:-}" ] && [ -d /data/data/com.termux ] || fail "not a Termux/bionic environment (PREFIX=${PREFIX:-unset})"
[ -f "$ROOT/packages/cli/script/build.ts" ] || fail "not a LarpCode checkout: $ROOT"

# The CI container runs bionic Termux on a Linux kernel, where
# process.platform reports "linux". Mark the environment explicitly so the
# compile-time switches in packages/cli/script/build.ts take the Termux path.
export TERMUX_VERSION="${TERMUX_VERSION:-termux}"

VERSION="${OPENCODE_VERSION:-$(tr -d '[:space:]' < VERSION)}"
case "$VERSION" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) fail "version must be semver-like, got '$VERSION'" ;;
esac
export OPENCODE_VERSION="$VERSION"

echo "== bionic bun =="
"$BUN_BIN" --version
case "$(file -b "$BUN_BIN" 2>/dev/null || echo unknown)" in
  *ELF*) fail "$BUN_BIN is a raw ELF, not the bionic launcher; FFI crashes during the build" ;;
esac

echo "== manifest delta (@androidtui natives) =="
"$BUN_BIN" script/termux/manifest.ts apply

echo "== bun install =="
# termux-docker has no /usr/bin/env, so every lifecycle script dies with
# "bad interpreter" (husky's shebang). Skip them there and run the one
# postinstall we actually need.
INSTALL_SCRIPTS=1
if [ ! -x /usr/bin/env ]; then
  INSTALL_SCRIPTS=0
  echo "no /usr/bin/env: installing without lifecycle scripts"
  "$BUN_BIN" install --ignore-scripts
else
  "$BUN_BIN" install
fi
[ "$INSTALL_SCRIPTS" = "1" ] || "$BUN_BIN" run --cwd packages/core fix-node-pty

echo "== compile: linux-arm64 target -> bionic binary =="
WEB_UI_FLAG="--skip-web-ui"
[ "${TERMUX_WEB_UI:-0}" = "1" ] && WEB_UI_FLAG=""
(
  cd packages/cli
  OPENCODE_TARGET=linux-arm64 LARPCODE_CLI_DISTRIBUTION=1 \
    "$BUN_BIN" run script/build.ts --skip-install $WEB_UI_FLAG
)

BINARY="$ROOT/packages/cli/dist/cli-linux-arm64/bin/opencode"
[ -f "$BINARY" ] || fail "build produced no binary at $BINARY"

echo "== verify =="
SIZE=$(stat -c %s "$BINARY")
[ "$SIZE" -gt 100000000 ] || fail "binary is suspiciously small ($SIZE bytes)"
file "$BINARY"
case "$(file -b "$BINARY")" in
  *"interpreter /system/bin/linker64"*) ;;
  *) fail "binary is not a bionic executable; the target/runtime pairing is wrong" ;;
esac

mkdir -p "$OUT"
cp "$BINARY" "$OUT/larpcode-android-arm64"
chmod 755 "$OUT/larpcode-android-arm64"

if [ -x /system/bin/linker64 ]; then
  "$OUT/larpcode-android-arm64" --version
else
  echo "host cannot exec the android binary; skipping --version probe"
fi

echo "== done =="
echo "  artifact: $OUT/larpcode-android-arm64 ($(du -h "$OUT/larpcode-android-arm64" | cut -f1))"
