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

# Stable maps 1:1 to an upstream release tag. Rolling dev builds have no release
# of their own, so reuse the newest upstream stable bundle — the web UI is a
# separate wasm app, and a stable bundle tracks dev within a minor.
if printf '%s' "${VERSION#v}" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
  TAG="v${VERSION#v}"
  echo "→ web bundle source: upstream ${TAG} (exact)"
else
  TAG="$(curl -fsSL --retry 3 --connect-timeout 15 --max-time 60 \
    'https://api.github.com/repos/anomalyco/opencode/releases?per_page=30' \
    | python3 -c 'import json,re,sys; d=json.load(sys.stdin); print(next(r["tag_name"] for r in d if not r["prerelease"] and re.match(r"^v[0-9]+\.[0-9]+\.[0-9]+$", r["tag_name"])))')"
  echo "→ web bundle source: newest upstream stable ${TAG} (rolling build ${VERSION})"
fi
[ -n "$TAG" ] || { echo "error: could not resolve an upstream web bundle tag" >&2; exit 1; }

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