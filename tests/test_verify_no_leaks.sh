#!/usr/bin/env bash
# Verifies scripts/verify-no-leaks.sh: source wiring plus real behaviour with
# stubs on PATH. No Docker daemon, no gitleaks binary, and no real credential
# is involved — the fake tokens are assembled at runtime, never committed.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

# shellcheck source=tests/helpers.sh
source tests/helpers.sh

script=scripts/verify-no-leaks.sh
makefile=Makefile

if [[ ! -f "$script" ]]; then
  printf 'FAIL: %s does not exist\n' "$script" >&2
  exit 1
fi

# --- source-level wiring ---------------------------------------------------
for needle in \
  'set -euo pipefail' \
  'gitleaks detect' \
  '--source . --no-git --redact' \
  'docker history' \
  'factory-worker:local' \
  '--no-trunc' \
  'docker logs' \
  'factory-worker' \
  'gh[pousr]_[A-Za-z0-9]{20,}' \
  'github_pat_[A-Za-z0-9_]{20,}' \
  'sk-[A-Za-z0-9]{20,}' \
  'exit 1'
do
  assert_file_contains "$script" "$needle" "verify-no-leaks source has <$needle>"
done

assert_file_contains "$makefile" 'verify-no-leaks:' \
  "Makefile defines the verify-no-leaks target"
assert_file_contains "$makefile" 'bash scripts/verify-no-leaks.sh' \
  "Makefile verify-no-leaks runs the leak script"

# --- behavioural checks with stubs ----------------------------------------
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
stub_dir="$tmp/bin"
mkdir -p "$stub_dir"

gitleaks_args="$tmp/gitleaks-args"
docker_args="$tmp/docker-args"
history_file="$tmp/history.out"
logs_file="$tmp/logs.out"
: > "$gitleaks_args"
: > "$docker_args"
: > "$history_file"
: > "$logs_file"

cat > "$stub_dir/gitleaks" <<EOF
#!/usr/bin/env bash
printf '%s ' "\$@" > "$gitleaks_args"
if [[ "\${GITLEAKS_FAIL:-0}" == "1" ]]; then
  printf 'finding: fake credential in tracked file\n' >&2
  exit 1
fi
exit 0
EOF

cat > "$stub_dir/docker" <<EOF
#!/usr/bin/env bash
printf '%s ' "\$@" >> "$docker_args"
printf '\n' >> "$docker_args"
case "\$1 \$2" in
  'image inspect')     [[ "\${IMAGE_PRESENT:-0}" == "1" ]] ;;
  'container inspect') [[ "\${CONTAINER_PRESENT:-0}" == "1" ]] ;;
  'history '*)         cat "$history_file" ;;
  'logs '*)            cat "$logs_file" ;;
  *) exit 2 ;;
esac
EOF
chmod +x "$stub_dir/gitleaks" "$stub_dir/docker"

# Shape-valid but clearly fake tokens, built at runtime so the committed test
# itself never contains a credential-shaped literal.
token_body="$(printf 'A%.0s' {1..24})"
fake_github_token="ghp_${token_body}"
fake_fine_grained_token="github_pat_${token_body}"
fake_openai_token="sk-${token_body}"

export PATH="$stub_dir:$PATH"

# 1. Clean checkout: no image and no container -> warn, skip, still PASS.
if ! out="$(GITLEAKS_FAIL=0 IMAGE_PRESENT=0 CONTAINER_PRESENT=0 \
  bash "$script" 2>&1)"; then
  printf 'FAIL: clean run with absent artifacts exited nonzero: %s\n' "$out" >&2
  exit 1
fi
assert_contains "$out" 'WARNING' "absent artifacts produce a warning"
assert_contains "$out" 'PASS' "absent artifacts do not fail the check"
assert_contains "$out" 'docker history' "history skip is named in the warning"
assert_contains "$out" 'docker logs' "logs skip is named in the warning"

# 2. A gitleaks finding must fail the check, even with no Docker artifacts.
if out="$(GITLEAKS_FAIL=1 IMAGE_PRESENT=0 CONTAINER_PRESENT=0 \
  bash "$script" 2>&1)"; then
  printf 'FAIL: a gitleaks finding did not exit nonzero\n' >&2
  exit 1
fi
assert_contains "$out" 'FAIL' "a gitleaks finding fails the check"

# 3. A token-shaped string in image history must fail the check.
printf '%s\n' "$fake_github_token" > "$history_file"
: > "$logs_file"
if out="$(GITLEAKS_FAIL=0 IMAGE_PRESENT=1 CONTAINER_PRESENT=0 \
  bash "$script" 2>&1)"; then
  printf 'FAIL: a token in docker history did not exit nonzero\n' >&2
  exit 1
fi
assert_contains "$out" 'docker history' "history finding names the failed check"

# 4. A token-shaped string in container logs must fail the check.
: > "$history_file"
printf '%s\n' "$fake_openai_token" > "$logs_file"
if out="$(GITLEAKS_FAIL=0 IMAGE_PRESENT=0 CONTAINER_PRESENT=1 \
  bash "$script" 2>&1)"; then
  printf 'FAIL: a token in docker logs did not exit nonzero\n' >&2
  exit 1
fi
assert_contains "$out" 'docker logs' "logs finding names the failed check"

# 4b. Fine-grained PATs are the credential type v0 actually uses; they must
# fail in both streams just like classic tokens.
printf '%s\n' "$fake_fine_grained_token" > "$history_file"
: > "$logs_file"
if out="$(GITLEAKS_FAIL=0 IMAGE_PRESENT=1 CONTAINER_PRESENT=0 \
  bash "$script" 2>&1)"; then
  printf 'FAIL: a fine-grained PAT in docker history did not exit nonzero\n' >&2
  exit 1
fi
assert_contains "$out" 'FAIL: docker history' \
  "fine-grained PAT in history names the failed check"
: > "$history_file"
printf '%s\n' "$fake_fine_grained_token" > "$logs_file"
if out="$(GITLEAKS_FAIL=0 IMAGE_PRESENT=0 CONTAINER_PRESENT=1 \
  bash "$script" 2>&1)"; then
  printf 'FAIL: a fine-grained PAT in docker logs did not exit nonzero\n' >&2
  exit 1
fi
assert_contains "$out" 'FAIL: docker logs' \
  "fine-grained PAT in logs names the failed check"

# 5. Artifacts present and clean -> PASS with no skip warnings.
: > "$history_file"
: > "$logs_file"
if ! out="$(GITLEAKS_FAIL=0 IMAGE_PRESENT=1 CONTAINER_PRESENT=1 \
  bash "$script" 2>&1)"; then
  printf 'FAIL: clean run with artifacts present exited nonzero: %s\n' "$out" >&2
  exit 1
fi
assert_not_contains "$out" 'WARNING' "present artifacts are checked, not skipped"
assert_contains "$out" 'PASS' "clean artifacts produce a PASS summary"

# 6. The exact documented commands and identifiers are used.
assert_file_contains "$gitleaks_args" '--source . --no-git --redact' \
  "gitleaks is invoked with the repo's documented flags"
assert_file_contains "$docker_args" 'history factory-worker:local --no-trunc' \
  "docker history targets factory-worker:local with --no-trunc"
assert_file_contains "$docker_args" 'logs factory-worker' \
  "docker logs targets factory-worker"

# 7. Regression: a token on the first line of output larger than the pipe
# buffer must still fail. With pipefail, grep -q used to exit on the first
# match, SIGPIPE-ing the producer (141) and making the pipeline's if-condition
# false, so the script printed PASS on a real finding.
{
  printf '%s\n' "$fake_github_token"
  head -c 2000000 /dev/zero | tr '\0' 'x'
} > "$tmp/large-history.out"
cp "$tmp/large-history.out" "$history_file"
: > "$logs_file"
if out="$(GITLEAKS_FAIL=0 IMAGE_PRESENT=1 CONTAINER_PRESENT=0 \
  bash "$script" 2>&1)"; then
  printf 'FAIL: early token in a 2MB docker history stream did not exit nonzero\n' >&2
  exit 1
fi
assert_contains "$out" 'FAIL: docker history' \
  "2MB history stream with an early token is detected"
assert_not_contains "$out" 'PASS' \
  "2MB history stream with an early token never reaches PASS"

{
  printf '%s\n' "$fake_openai_token"
  head -c 2000000 /dev/zero | tr '\0' 'x'
} > "$logs_file"
: > "$history_file"
if out="$(GITLEAKS_FAIL=0 IMAGE_PRESENT=0 CONTAINER_PRESENT=1 \
  bash "$script" 2>&1)"; then
  printf 'FAIL: early token in a 2MB docker logs stream did not exit nonzero\n' >&2
  exit 1
fi
assert_contains "$out" 'FAIL: docker logs' \
  "2MB logs stream with an early token is detected"
assert_not_contains "$out" 'PASS' \
  "2MB logs stream with an early token never reaches PASS"
