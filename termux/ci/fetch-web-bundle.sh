#!/usr/bin/env bash
# fetch-web-bundle.sh — download an upstream CLI release and extract the Rune
# Web bundle it embeds, so an opencode-bionic build can embed the web UI.
#
# Upstream builds Rune Web with a Rust/wasm toolchain (a ~90-minute x64 job);
# that is not reproducible in termux-docker. The same bundle already ships
# inside upstream's own release binary, so we reuse it instead of rebuilding.
#
# Usage: fetch-web-bundle.sh <out_dir>
# Env:   OPENCODE_VERSION   the build's version: a stable vX.Y.Z, or a rolling
#                           vX.Y.Z-dev.<sha> / vX.Y.Z-v1.<sha> string
#        OPENCODE_WEB_ARCH  upstream CLI arch to extract from (default: arm64)

set -euo pipefail

OUT="${1:?usage: fetch-web-bundle.sh <out_dir>}"
VERSION="${OPENCODE_VERSION:?OPENCODE_VERSION must be set}"
ARCH="${OPENCODE_WEB_ARCH:-arm64}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

base="${VERSION#v}"; base="${base%%-*}"
asset_url() {
  printf 'https://github.com/anomalyco/opencode/releases/download/%s/opencode-linux-%s.tar.gz' "$1" "$ARCH"
}

# Prefer the build's own base version when it maps to a release (stable, and a
# rolling build whose base version just shipped). A dev build whose own version
# has no release yet falls back to the newest upstream stable bundle — the web
# UI is a separate wasm app, and a stable bundle tracks dev within a minor.
TAG=""
if printf '%s' "$base" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
  echo "→ trying upstream v${base} for ${VERSION}"
  if curl -fL --retry 3 --connect-timeout 15 --max-time 900 -o "$TMP/cli.tgz" "$(asset_url "v${base}")"; then
    TAG="v${base}"
  fi
fi
if [ -z "$TAG" ]; then
  TAG="$(curl -fsSL --retry 3 --connect-timeout 15 --max-time 60 \
    'https://api.github.com/repos/anomalyco/opencode/releases?per_page=30' \
    | python3 -c 'import json,re,sys; d=json.load(sys.stdin); print(next(r["tag_name"] for r in d if not r["prerelease"] and re.match(r"^v[0-9]+\.[0-9]+\.[0-9]+$", r["tag_name"])))')"
  echo "→ no release for ${VERSION}; using newest upstream stable ${TAG}"
  curl -fL --retry 3 --connect-timeout 15 --max-time 900 -o "$TMP/cli.tgz" "$(asset_url "$TAG")"
fi
[ -n "$TAG" ] || { echo "error: could not resolve an upstream web bundle tag" >&2; exit 1; }

tar -xzf "$TMP/cli.tgz" -C "$TMP"
BIN="$(find "$TMP" -maxdepth 2 -type f -name opencode | head -1)"
[ -n "$BIN" ] || { echo "error: no opencode binary inside the $TAG asset" >&2; exit 1; }

OFF="$(grep -abo '"index.html":\[' "$BIN" | head -1 | cut -d: -f1 || true)"
[ -n "$OFF" ] || { echo "error: no AppArchive index found in $BIN (upstream changed its layout)" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bun "$SCRIPT_DIR/extract-web-bundle.ts" "$BIN" "$OUT" "$OFF"

for a in index.html boot.js app.js app_bg.wasm; do
  [ -f "$OUT/$a" ] || { echo "error: extracted bundle is missing $a" >&2; exit 1; }
done
echo "→ web bundle ready at $OUT ($(find "$OUT" -type f | wc -l) files, $(du -sh "$OUT" | cut -f1)) from ${TAG}"