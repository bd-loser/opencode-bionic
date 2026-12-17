#!/usr/bin/env bash
# Runs on the GitHub Actions runner (ubuntu-24.04-arm). Sets up a
# world-writable /out dir on the host, then runs termux-docker with the
# repo mounted at /workspace and the out dir mounted at /out. The
# container script (termux/ci/build-in-container.sh) does the actual work.
#
# Env inputs:
#   GITHUB_WORKSPACE   set by Actions; the checked-out repo
#   OPENCODE_VERSION   optional; forwarded to the container script
#   OPENCODE_CHANNEL   optional; forwarded to the container script
#   OPENCODE_UPSTREAM_REF
#                      optional; forwarded to the container script. Builds
#                      from a branch/commit instead of a release tag.
#
# Output:
#   $OUT_HOST/opencode         the built binary
#   $OUT_HOST/opencode.sha256  sha256 of the binary
#
# OUT_HOST is echoed to stdout so callers (release.yml) can capture it.

set -euo pipefail

: "${GITHUB_WORKSPACE:?GITHUB_WORKSPACE must be set}"

# /workspace is READ-ONLY for the container's `system` user (termux-docker
# drops privs regardless of --user), so we mount a SECOND directory that
# the runner pre-creates with world-writable perms.
mkdir -p "$GITHUB_WORKSPACE/../out"
OUT_HOST="$(cd "$GITHUB_WORKSPACE/../out" && pwd)"
chmod 0777 "$OUT_HOST"
echo "OUT_HOST=$OUT_HOST" >&2

# The container drops inherited environment variables, so pass them through
# the writable /out mount.
cat > "$OUT_HOST/build-env.sh" <<EOF
export OPENCODE_VERSION='${OPENCODE_VERSION:-}'
export OPENCODE_CHANNEL='${OPENCODE_CHANNEL:-}'
export OPENCODE_UPSTREAM_REF='${OPENCODE_UPSTREAM_REF:-}'
export OPENCODE_WEB_UI='${OPENCODE_WEB_UI:-0}'
EOF
chmod 0644 "$OUT_HOST/build-env.sh"

# Rune Web: upstream replaced the old Vite packages/app web UI with a Rust/wasm
# app whose toolchain termux-docker cannot reproduce. Recover the exact bundle
# upstream already embeds in its own release binary (stable tag only — rolling
# dev/v1 refs have no upstream asset) and hand it to the container as
# OPENCODE_WEB_DIR so stable/v1 still ship the web UI.
if [ "${OPENCODE_WEB_UI:-0}" = "1" ] && [ -z "${OPENCODE_UPSTREAM_REF:-}" ] && [ -n "${OPENCODE_VERSION:-}" ]; then
  if bash "$GITHUB_WORKSPACE/termux/ci/fetch-web-bundle.sh" "$OUT_HOST/web"; then
    echo "export OPENCODE_WEB_DIR='/out/web'" >> "$OUT_HOST/build-env.sh"
  else
    echo "::warning::could not fetch the upstream Rune Web bundle — building headless"
  fi
else
  echo "web UI: not requested or no stable upstream tag to recover it from — headless"
fi

docker run --rm \
  -v "$GITHUB_WORKSPACE:/workspace" \
  -v "$OUT_HOST:/out" \
  -w /workspace \
  termux/termux-docker:aarch64 \
  bash /workspace/termux/ci/build-in-container.sh

# Print the path last so callers can grab it with `tail -n1`.
echo "$OUT_HOST"
