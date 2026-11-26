#!/usr/bin/env bash
# Operator-side leak check: tracked files, image history, and container logs.
#
# The gitleaks scan always runs and always fails on a real finding. Docker
# checks are skipped with a clear warning when the image or container is not
# present (e.g. on a clean checkout); they still fail on any token-shaped
# string when the artifacts do exist. This is intentionally a local check, not
# a CI step: CI has neither the built image nor a running container.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

IMAGE='factory-worker:local'
CONTAINER='factory-worker'
# GitHub PATs (classic gh[pousr]_ and fine-grained github_pat_) plus
# OpenAI-style sk- API keys.
TOKEN_PATTERN='gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9]{20,}'
skipped=0

# Capture Docker output before scanning it. grep -q stops at the first match;
# piped directly, that SIGPIPEs a producer still writing a large stream (141),
# and with pipefail the pipeline's false status would hide a real finding.
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
history_file="$tmp_dir/history.out"
logs_file="$tmp_dir/logs.out"

# Tracked files: gitleaks exits nonzero on a finding and is redacted so the
# value itself never reaches the terminal.
printf '==> gitleaks detect (tracked files)\n'
if ! gitleaks detect --source . --no-git --redact; then
  printf 'FAIL: gitleaks found a credential in tracked files\n' >&2
  exit 1
fi

# Image layers: inspect guards the history check so a clean checkout warns
# instead of failing on a missing image.
if docker image inspect "$IMAGE" >/dev/null 2>&1; then
  printf '==> docker history %s\n' "$IMAGE"
  docker history "$IMAGE" --no-trunc > "$history_file" 2>/dev/null || true
  if grep -Eqi -- "$TOKEN_PATTERN" "$history_file"; then
    printf 'FAIL: docker history of %s contains a token-shaped string\n' "$IMAGE" >&2
    exit 1
  fi
else
  printf 'WARNING: image %s not found; skipping docker history check (run make build first)\n' \
    "$IMAGE" >&2
  skipped=$((skipped + 1))
fi

# Container logs: same token shapes, scanned from both stdout and stderr.
if docker container inspect "$CONTAINER" >/dev/null 2>&1; then
  printf '==> docker logs %s\n' "$CONTAINER"
  docker logs "$CONTAINER" > "$logs_file" 2>&1 || true
  if grep -Eqi -- "$TOKEN_PATTERN" "$logs_file"; then
    printf 'FAIL: docker logs of %s contains a token-shaped string\n' "$CONTAINER" >&2
    exit 1
  fi
else
  printf 'WARNING: container %s not found; skipping docker logs check (run make run first)\n' \
    "$CONTAINER" >&2
  skipped=$((skipped + 1))
fi

if (( skipped > 0 )); then
  printf 'PASS: gitleaks clean; %d docker check(s) skipped (see warnings above)\n' \
    "$skipped"
else
  printf 'PASS: gitleaks, docker history, and docker logs are clean\n'
fi
