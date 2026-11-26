#!/usr/bin/env bash
# Verifies the pinned multi-arch image definition and the Compose wiring:
# exact versions, no secret inputs, five rw state mounts, and a read-only
# container with an ephemeral /tmp.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

# shellcheck source=tests/helpers.sh
source tests/helpers.sh

dockerfile=docker/Dockerfile
compose=compose.yaml
makefile=Makefile

for needle in \
  'FROM node:22-bookworm-slim' \
  'ARG GH_VERSION=2.103.3' \
  '@mariozechner/pi-coding-agent@0.73.1' \
  'PI_TELEMETRY=0' \
  'PI_SKIP_VERSION_CHECK=1' \
  'USER worker'
do
  assert_file_contains "$dockerfile" "$needle" "Dockerfile contains <$needle>"
done

# No credential material may enter the image via build args or a copied .env.
for pattern in 'ARG .*KEY' 'ARG .*TOKEN' 'ARG .*SECRET' 'COPY .*\.env'; do
  if grep -Eq -- "$pattern" "$dockerfile"; then
    printf 'FAIL: Dockerfile must not match <%s>\n' "$pattern" >&2
    exit 1
  fi
  printf 'PASS: Dockerfile has no <%s>\n' "$pattern"
done

for needle in \
  'factory-worker:local' \
  './state/work:/work:rw' \
  './state/pi:/state/pi:rw' \
  './state/gnupg:/state/gnupg:rw' \
  './state/password-store:/state/.password-store:rw' \
  './state/lessons:/state/lessons:rw' \
  'HOME=/state/pi' \
  'PI_CODING_AGENT_DIR=/state/pi' \
  'PI_CODING_AGENT_SESSION_DIR=/state/pi/sessions' \
  'read_only: true' \
  'tmpfs:' \
  '- /tmp'
do
  assert_file_contains "$compose" "$needle" "compose contains <$needle>"
done

# Credentials are read from pass at runtime, never injected as env entries.
for needle in 'GH_TOKEN' 'ANTHROPIC_API_KEY'; do
  if grep -qF -- "$needle" "$compose"; then
    printf 'FAIL: compose must not inject <%s>\n' "$needle" >&2
    exit 1
  fi
  printf 'PASS: compose does not inject <%s>\n' "$needle"
done

assert_file_contains "$makefile" 'MULTIARCH' "Makefile wires MULTIARCH into build"
assert_file_contains "$makefile" 'docker compose up -d factory-worker' \
  "Makefile run target starts the detached Compose service"
