#!/usr/bin/env bash
# Runs on the GitHub Actions runner (ubuntu-24.04-arm). Creates a
# world-writable /out directory, then builds inside termux/termux-docker so the
# compiler, the patched Bun runtime, and the produced binary all share the
# Android/bionic target.
#
# The container drops inherited environment variables and cannot write to
# /workspace, so the version/code is passed through /out/build-env.sh and the
# checkout is copied inside the container.
#
# env:
#   GITHUB_WORKSPACE     set by Actions, the checkout
#   OPENCODE_VERSION     version to stamp (default: VERSION in the checkout)
#   TERMUX_WEB_UI=1      embed the web UI
#
# output: $OUT_HOST/larpcode-android-arm64

set -euo pipefail

: "${GITHUB_WORKSPACE:?GITHUB_WORKSPACE must be set}"

OUT_HOST="$(cd "$GITHUB_WORKSPACE/.." && pwd)/out"
mkdir -p "$OUT_HOST"
chmod 0777 "$OUT_HOST"

cat > "$OUT_HOST/build-env.sh" <<EOF
export OPENCODE_VERSION='${OPENCODE_VERSION:-}'
export TERMUX_WEB_UI='${TERMUX_WEB_UI:-0}'
EOF
chmod 0644 "$OUT_HOST/build-env.sh"

docker run --rm \
  -v "$GITHUB_WORKSPACE:/workspace" \
  -v "$OUT_HOST:/out" \
  -w /workspace \
  termux/termux-docker:aarch64 \
  bash /workspace/script/termux/ci/build-in-container.sh

[ -f "$OUT_HOST/larpcode-android-arm64" ] || {
  echo "container finished without producing $OUT_HOST/larpcode-android-arm64" >&2
  exit 1
}

# The artifact is owned by the container's `system` user (uid 1000) on the host
# filesystem, so the runner user cannot chmod it. build.sh already sets 0755.
[ -x "$OUT_HOST/larpcode-android-arm64" ] || echo "warning: artifact is not executable" >&2

echo "$OUT_HOST"
