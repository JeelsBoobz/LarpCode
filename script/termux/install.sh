#!/data/data/com.termux/files/usr/bin/bash
# Installs (or updates) the LarpCode CLI on Termux/Android.
#
# usage:
#   bash install-termux.sh                 # latest release
#   bash install-termux.sh --version 1.0.3 # a specific release
#   bash install-termux.sh --binary ./larpcode-android-arm64
#
# The download is verified against cli.json from the same release. The binary
# lands in $PREFIX/lib/larpcode/larpcode, and $PREFIX/bin/larpcode symlinks to
# it, which is also where `larpcode upgrade` writes a new build.

set -euo pipefail

REPOSITORY="__LARPCODE_REPOSITORY__"
VERSION=""
LOCAL_BINARY=""

while [ $# -gt 0 ]; do
  case "$1" in
    --version)
      VERSION="${2:?--version needs a value}"
      shift 2
      ;;
    --binary)
      LOCAL_BINARY="${2:?--binary needs a value}"
      shift 2
      ;;
    -h | --help)
      sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

[ -n "${PREFIX:-}" ] || {
  echo "PREFIX is not set: this installer only runs inside Termux." >&2
  exit 1
}

command -v curl >/dev/null || {
  echo "curl is required: pkg install curl" >&2
  exit 1
}

MANIFEST_URL="https://github.com/${REPOSITORY}/releases/latest/download/cli.json"
if [ -n "$VERSION" ]; then
  VERSION="${VERSION#v}"
  MANIFEST_URL="https://github.com/${REPOSITORY}/releases/download/v${VERSION}/cli.json"
fi

TMP="$(mktemp -d "${TMPDIR:-$PREFIX/tmp}/larpcode-install.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

SOURCE="$LOCAL_BINARY"
if [ -z "$SOURCE" ]; then
  echo "→ release manifest: $MANIFEST_URL"
  curl -fsSL "$MANIFEST_URL" -o "$TMP/cli.json" || {
    echo "could not download the release manifest from $REPOSITORY" >&2
    exit 1
  }

  if command -v python3 >/dev/null; then
    ASSET_URL="$(python3 - "$TMP/cli.json" <<'PY'
import json, sys
asset = (json.load(open(sys.argv[1])).get("assets") or {}).get("android-arm64") or {}
print(asset.get("url", ""))
PY
)"
    ASSET_SHA="$(python3 - "$TMP/cli.json" <<'PY'
import json, sys
asset = (json.load(open(sys.argv[1])).get("assets") or {}).get("android-arm64") or {}
print(asset.get("sha256", ""))
PY
)"
  else
    ASSET_URL="$(grep -A4 '"android-arm64"' "$TMP/cli.json" | sed -n 's/.*"url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
    ASSET_SHA="$(grep -A4 '"android-arm64"' "$TMP/cli.json" | sed -n 's/.*"sha256"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -1)"
  fi

  [ -n "$ASSET_URL" ] && [ -n "$ASSET_SHA" ] || {
    echo "release manifest has no android-arm64 asset" >&2
    exit 1
  }

  echo "→ downloading $(basename "$ASSET_URL")"
  curl -fL --retry 3 "$ASSET_URL" -o "$TMP/larpcode-android-arm64" || {
    echo "download failed" >&2
    exit 1
  }

  ACTUAL="$(sha256sum "$TMP/larpcode-android-arm64" | cut -d' ' -f1)"
  if [ "$ACTUAL" != "$ASSET_SHA" ]; then
    echo "checksum mismatch: expected $ASSET_SHA, got $ACTUAL" >&2
    exit 1
  fi
  SOURCE="$TMP/larpcode-android-arm64"
fi

[ -f "$SOURCE" ] || {
  echo "binary not found: $SOURCE" >&2
  exit 1
}

mkdir -p "$PREFIX/lib/larpcode"
install -m 755 "$SOURCE" "$PREFIX/lib/larpcode/larpcode.new"
mv -f "$PREFIX/lib/larpcode/larpcode.new" "$PREFIX/lib/larpcode/larpcode"
ln -sf "$PREFIX/lib/larpcode/larpcode" "$PREFIX/bin/larpcode"

echo "→ installed $($PREFIX/bin/larpcode --version)"
echo
echo "run: larpcode"
echo "update later: larpcode upgrade   (or rerun this installer)"
