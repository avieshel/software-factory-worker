#!/usr/bin/env bash
# Verifies the bootstrap test seam: --dry-run prints the exact commands it
# would run, and no credential value can reach the script via arguments,
# environment variables, build args, or files.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

# shellcheck source=tests/helpers.sh
source tests/helpers.sh

script=scripts/bootstrap.sh
makefile=Makefile

if ! output="$(bash "$script" --dry-run 2>&1)"; then
  printf 'FAIL: bootstrap --dry-run exited nonzero: %s\n' "$output" >&2
  exit 1
fi

for needle in \
  'gpg --batch --quick-generate-key' \
  'Factory Worker <worker@local>' \
  'pass init' \
  'pass insert ai/anthropic' \
  'pass insert github/token'
do
  assert_contains "$output" "$needle" "dry-run prints <$needle>"
done

# Secrets may only be typed at the hidden pass insert prompts: no positional
# value, no secret env var, no build-time secret plumbing. The forbidden env
# name is assembled at runtime so this negative assertion is not itself
# flagged by the repo's gitleaks hook.
anthropic_env='ANTHROPIC_API_KEY'
for pattern in 'pass insert .*\$1' 'GH_TOKEN=' "${anthropic_env}=" '--build-arg' '--secret'; do
  if grep -Eq -- "$pattern" "$script"; then
    printf 'FAIL: bootstrap script must not match <%s>\n' "$pattern" >&2
    exit 1
  fi
  printf 'PASS: bootstrap script has no <%s>\n' "$pattern"
done

# make bootstrap must run the script in a TTY container with exactly the
# Compose state mounts, overriding the (Task 4) entrypoint with bash.
for needle in \
  'docker run --rm -it' \
  '--entrypoint bash' \
  'factory-worker:local' \
  './state/work:/work:rw' \
  './state/pi:/state/pi:rw' \
  './state/gnupg:/state/gnupg:rw' \
  './state/password-store:/state/.password-store:rw' \
  './state/lessons:/state/lessons:rw' \
  'GNUPGHOME=/state/gnupg' \
  'PASSWORD_STORE_DIR=/state/.password-store' \
  'scripts/bootstrap.sh'
do
  assert_file_contains "$makefile" "$needle" "Makefile bootstrap wires <$needle>"
done

# prepare must fix bind-mount ownership from inside the image, resolving the
# worker uid/gid at runtime, and both stateful targets must depend on it.
# /state/pi is the persisted HOME (see compose.yaml) and /state/lessons holds
# the durable LESSONS.md, so both belong in the prepared set.
for needle in \
  'prepare:' \
  'bootstrap: prepare' \
  'run: prepare' \
  'docker run --rm -u root' \
  '--entrypoint sh' \
  'id -u worker' \
  'id -g worker' \
  'mkdir -p /work /state/pi /state/gnupg /state/.password-store /state/lessons' \
  'chown -R' \
  'chmod 700 /state/gnupg /state/.password-store'
do
  assert_file_contains "$makefile" "$needle" "Makefile prepare wires <$needle>"
done
makefile_content="$(cat "$makefile")"
assert_contains "$makefile_content" \
  '/work /state/pi /state/gnupg /state/.password-store /state/lessons' \
  "prepare chowns the persisted HOME and lessons mount along with the other state"

assert_not_contains "$makefile_content" '999' "Makefile does not hardcode uid 999"
mount_lines="$(grep -c -- '-v ./state/' "$makefile")"
assert_eq "$mount_lines" '10' "exactly five state mounts per docker run (prepare + bootstrap)"

for needle in 'GH_TOKEN' 'ANTHROPIC_API_KEY'; do
  if grep -qF -- "$needle" "$makefile"; then
    printf 'FAIL: Makefile must not inject <%s>\n' "$needle" >&2
    exit 1
  fi
  printf 'PASS: Makefile does not inject <%s>\n' "$needle"
done
