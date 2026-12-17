#!/usr/bin/env bash
# fetch-web-bundle.sh — download upstream's CLI release and extract the Rune Web
# bundle it embeds, so a stable opencode-bionic build can embed the web UI.
#
# Upstream builds Rune Web with a Rust/wasm toolchain (a ~90-minute x64 job);
# that is not reproducible in termux-docker. The same bundle already ships
# inside upstream's own release binary, so we reuse it instead of rebuilding.
#
# Usage: fetch-web-bundle.sh <out_dir>
# Env:   OPENCODE_VERSION  version whose upstream release to use (e.g. 2.6.0)
#        OPENCODE_WEB_ARCH upstream CLI arch to extract from (default: arm64)

set -euo pipefail

OUT="${1:?usage: fetch-web-bundle.sh <out_dir>}"
VERSION="${OPENCODE_VERSION:?OPENCODE_VERSION must be set}"
ARCH="${OPENCODE_WEB_ARCH:-arm64}"
TAG="v${VERSION#v}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
URL="https://github.com/anomalyco/opencode/releases/download/${TAG}/opencode-linux-${ARCH}.tar.gz"

echo "→ fetching upstream ${TAG} ${ARCH} CLI to recover the embedded Rune Web bundle"
curl -fL --retry 3 --connect-timeout 15 --max-time 900 -o "$TMP/cli.tgz" "$URL"
tar -xzf "$TMP/cli.tgz" -C "$TMP"
BIN="$(find "$TMP" -maxdepth 2 -type f -name opencode | head -1)"
[ -n "$BIN" ] || { echo "error: no opencode binary inside $URL" >&2; exit 1; }

OFF="$(grep -abo '"index.html":\[' "$BIN" | head -1 | cut -d: -f1 || true)"
[ -n "$OFF" ] || { echo "error: no AppArchive index found in $BIN (upstream changed its layout)" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bun "$SCRIPT_DIR/extract-web-bundle.ts" "$BIN" "$OUT" "$OFF"

for a in index.html boot.js app.js app_bg.wasm; do
  [ -f "$OUT/$a" ] || { echo "error: extracted bundle is missing $a" >&2; exit 1; }
done
echo "→ web bundle ready at $OUT ($(find "$OUT" -type f | wc -l) files, $(du -sh "$OUT" | cut -f1))"