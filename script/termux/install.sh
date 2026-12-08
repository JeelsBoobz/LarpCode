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

# The CLI shells opencode.ai requests out to curl-impersonate for a real
# browser TLS fingerprint; Termux's own curl has no --impersonate. The
# upstream Android build is static apart from libc++_shared.so, which
# $PREFIX/lib already provides. Optional: a failed download leaves the CLI
# fully usable on native TLS, so this never fails the install.
IMPERSONATE_VERSION="2.4.2"
IMPERSONATE_URL="https://github.com/lexiforest/curl-impersonate/releases/download/v${IMPERSONATE_VERSION}/curl-impersonate-v${IMPERSONATE_VERSION}.aarch64-linux-android.tar.gz"
IMPERSONATE_SHA256="f95e7621bd7880e489d9d744345b41b9a0db1a411c43fd38f38b89912c4af11b"
IMPERSONATE_DIR="$PREFIX/lib/larpcode/deps/impersonate"

install_impersonate() {
  if [ "${LARPCODE_SKIP_IMPERSONATE:-0}" = "1" ]; then
    echo "→ curl-impersonate: skipped (LARPCODE_SKIP_IMPERSONATE=1)"
    return 0
  fi
  case "$(uname -m)" in
    aarch64 | arm64) ;;
    *)
      echo "→ curl-impersonate: skipped (no Android build for $(uname -m))"
      return 0
      ;;
  esac
  if [ -x "$IMPERSONATE_DIR/curl-impersonate" ]; then
    echo "→ curl-impersonate: already installed"
    return 0
  fi
  echo "→ curl-impersonate: downloading v${IMPERSONATE_VERSION}"
  curl -fL --retry 3 "$IMPERSONATE_URL" -o "$TMP/curl-impersonate.tar.gz" || {
    echo "  download failed; opencode.ai will use native TLS" >&2
    return 0
  }
  local actual
  actual="$(sha256sum "$TMP/curl-impersonate.tar.gz" | cut -d' ' -f1)"
  if [ "$actual" != "$IMPERSONATE_SHA256" ]; then
    echo "  checksum mismatch (expected $IMPERSONATE_SHA256, got $actual); skipping" >&2
    return 0
  fi
  mkdir -p "$TMP/impersonate-extract"
  tar -xzf "$TMP/curl-impersonate.tar.gz" -C "$TMP/impersonate-extract" || {
    echo "  extraction failed; opencode.ai will use native TLS" >&2
    return 0
  }
  local binary=""
  while IFS= read -r candidate; do
    binary="$candidate"
    break
  done < <(find "$TMP/impersonate-extract" -type f -name curl-impersonate)
  if [ -z "$binary" ]; then
    echo "  archive has no curl-impersonate binary; skipping" >&2
    return 0
  fi
  mkdir -p "$IMPERSONATE_DIR"
  install -m 755 "$binary" "$IMPERSONATE_DIR/curl-impersonate"
  echo "→ curl-impersonate: installed to $IMPERSONATE_DIR/curl-impersonate"
}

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

install_impersonate

echo "→ installed $($PREFIX/bin/larpcode --version)"
echo
echo "run: larpcode"
echo "update later: larpcode upgrade   (or rerun this installer)"
