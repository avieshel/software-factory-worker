#!/usr/bin/env bash
# Verifies the pass-backed gh wrapper and the Pi entrypoint entirely with
# stubs on PATH: no real credential, gh, tmux, pi, or long-lived sleep is used.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

# shellcheck source=tests/helpers.sh
source tests/helpers.sh

wrapper=docker/bin/gh-wrapper
entrypoint=docker/entrypoint.sh
dockerfile=docker/Dockerfile

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

stub_dir="$tmp/bin"
mkdir -p "$stub_dir"

token_file="$tmp/gh-token"
api_file="$tmp/pi-api-key"
tmux_file="$tmp/tmux-args"
wrapper_out="$tmp/wrapper.out"
entry_out="$tmp/entrypoint.out"
failure_out="$tmp/entrypoint-failure.out"

cat > "$stub_dir/pass" <<'EOF'
#!/usr/bin/env bash
# NO_SECRETS=1 simulates a fresh container before `make bootstrap`.
if [[ -n "${NO_SECRETS-}" ]]; then
  exit 1
fi
case "$1 ${2-}" in
  'show github/token') printf '%s\n' TEST_TOKEN_SENTINEL ;;
  'show ai/anthropic') printf '%s\n' TEST_API_SENTINEL ;;
  *) exit 1 ;;
esac
EOF

cat > "$stub_dir/gh-real" <<EOF
#!/usr/bin/env bash
if [[ -z "\${GH_TOKEN-}" ]]; then
  printf 'error: no GitHub token available\n' >&2
  exit 1
fi
printf 'GH_TOKEN=%s\n' "\${GH_TOKEN-}" > "$token_file"
printf '%s\n' "\$@" >> "$token_file"
EOF

cat > "$stub_dir/tmux" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$tmux_file"
# Emulate tmux launching the session command with the inherited environment.
if [[ "\${@: -1}" == "pi" ]]; then
  pi
fi
EOF

cat > "$stub_dir/pi" <<EOF
#!/usr/bin/env bash
printf 'ANTHROPIC_API_KEY=%s\n' "\${ANTHROPIC_API_KEY-}" > "$api_file"
EOF

# The real entrypoint ends with `exec sleep infinity`; a stub keeps the test
# finite while still exercising that final line.
cat > "$stub_dir/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

# In the image `gh` IS the wrapper (the Dockerfile copies it there), so make
# PATH's `gh` resolve to the repo copy for the entrypoint test.
ln -s "$root/$wrapper" "$stub_dir/gh"
chmod +x "$stub_dir/pass" "$stub_dir/gh-real" "$stub_dir/tmux" \
  "$stub_dir/pi" "$stub_dir/sleep"

export PATH="$stub_dir:$PATH"

if [[ ! -f "$wrapper" ]]; then
  printf 'FAIL: %s does not exist\n' "$wrapper" >&2
  exit 1
fi
if [[ ! -f "$entrypoint" ]]; then
  printf 'FAIL: %s does not exist\n' "$entrypoint" >&2
  exit 1
fi

# --- gh-wrapper -----------------------------------------------------------
if ! bash "$wrapper" issue view 12 >"$wrapper_out" 2>&1; then
  printf 'FAIL: gh-wrapper exited nonzero: %s\n' "$(cat "$wrapper_out")" >&2
  exit 1
fi
assert_file_contains "$token_file" 'GH_TOKEN=TEST_TOKEN_SENTINEL' \
  "gh-wrapper injects the pass token as GH_TOKEN into gh-real"
for arg in issue view 12; do
  assert_file_contains "$token_file" "$arg" "gh-wrapper forwards <$arg> to gh-real"
done
wrapper_output="$(cat "$wrapper_out")"
assert_not_contains "$wrapper_output" 'TEST_TOKEN_SENTINEL' \
  "gh-wrapper output does not leak the token"
assert_not_contains "$wrapper_output" 'TEST_API_SENTINEL' \
  "gh-wrapper output does not leak the API key"

# --- entrypoint -----------------------------------------------------------
: > "$token_file"
if ! bash "$entrypoint" >"$entry_out" 2>&1; then
  printf 'FAIL: entrypoint exited nonzero: %s\n' "$(cat "$entry_out")" >&2
  exit 1
fi
assert_file_contains "$api_file" 'ANTHROPIC_API_KEY=TEST_API_SENTINEL' \
  "Pi process inherits ANTHROPIC_API_KEY from pass"
for arg in new-session -d -s factory -c /work; do
  assert_file_contains "$tmux_file" "$arg" "tmux called with <$arg>"
done
assert_file_contains "$token_file" 'GH_TOKEN=TEST_TOKEN_SENTINEL' \
  "gh auth setup-git resolves the token from pass through the wrapper"
for arg in auth setup-git; do
  assert_file_contains "$token_file" "$arg" \
    "entrypoint runs gh auth setup-git through the wrapper (<$arg>)"
done
entry_output="$(cat "$entry_out")"
assert_not_contains "$entry_output" 'TEST_TOKEN_SENTINEL' \
  "entrypoint output does not leak the token"
assert_not_contains "$entry_output" 'TEST_API_SENTINEL' \
  "entrypoint output does not leak the API key"

# --- entrypoint with an empty pass store (before bootstrap) ---------------
no_secret_out="$tmp/entrypoint-no-secrets.out"
: > "$token_file"
: > "$tmux_file"
: > "$api_file"
if ! NO_SECRETS=1 bash "$entrypoint" >"$no_secret_out" 2>&1; then
  printf 'FAIL: entrypoint aborted with an empty pass store: %s\n' \
    "$(cat "$no_secret_out")" >&2
  exit 1
fi
for arg in new-session -d -s factory -c /work pi; do
  assert_file_contains "$tmux_file" "$arg" \
    "no-secret entrypoint still starts tmux with <$arg>"
done
assert_not_contains "$(cat "$token_file")" 'TEST_TOKEN_SENTINEL' \
  "no-secret entrypoint passes no token value to gh-real"
no_secret_output="$(cat "$no_secret_out")"
assert_not_contains "$no_secret_output" 'TEST_TOKEN_SENTINEL' \
  "no-secret entrypoint does not print the token"
assert_not_contains "$no_secret_output" 'TEST_API_SENTINEL' \
  "no-secret entrypoint does not print the API key"
assert_contains "$no_secret_output" 'warning: Anthropic API key not configured yet' \
  "no-secret entrypoint warns about the missing API key"
assert_contains "$no_secret_output" 'warning: GitHub token not configured yet' \
  "no-secret entrypoint warns about the missing GitHub token"
assert_not_contains "$(cat "$api_file")" 'TEST_API_SENTINEL' \
  "Pi starts without the API key before bootstrap"

# --- entrypoint with a token but a real setup-git failure ------------------
# A configured token must not be reported as "not configured"; a genuine
# setup-git failure gets its own warning and never prints the token.
fail_bin="$tmp/fail-bin"
mkdir -p "$fail_bin"
cat > "$fail_bin/gh-real" <<'EOF'
#!/usr/bin/env bash
printf 'simulated gh auth setup-git failure\n' >&2
exit 1
EOF
chmod +x "$fail_bin/gh-real"
: > "$token_file"
if ! PATH="$fail_bin:$PATH" bash "$entrypoint" >"$failure_out" 2>&1; then
  printf 'FAIL: entrypoint aborted on a gh auth setup-git failure: %s\n' \
    "$(cat "$failure_out")" >&2
  exit 1
fi
failure_output="$(cat "$failure_out")"
assert_contains "$failure_output" 'warning: gh auth setup-git failed' \
  "a real setup-git failure gets its own warning"
assert_not_contains "$failure_output" 'GitHub token not configured yet' \
  "a real setup-git failure is not reported as a missing token"
assert_not_contains "$failure_output" 'TEST_TOKEN_SENTINEL' \
  "setup-git failure warning does not leak the token"

# --- source-level guards --------------------------------------------------
for script in "$wrapper" "$entrypoint"; do
  content="$(cat "$script")"
  name="$(basename "$script")"
  assert_not_contains "$content" 'set -x' "$name has no set -x"
  assert_not_contains "$content" 'echo "$GH_TOKEN"' "$name never echoes GH_TOKEN"
  assert_not_contains "$content" 'echo "$ANTHROPIC_API_KEY"' \
    "$name never echoes ANTHROPIC_API_KEY"
done

# --- image wiring ---------------------------------------------------------
for needle in \
  'COPY docker/bin/gh-wrapper /usr/local/bin/gh' \
  'COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh' \
  'RUN chmod 0755 /usr/local/bin/gh /usr/local/bin/entrypoint.sh'
do
  assert_file_contains "$dockerfile" "$needle" "Dockerfile contains <$needle>"
done
assert_file_contains compose.yaml 'container_name: factory-worker' \
  "compose pins the container name to factory-worker"
assert_file_contains compose.yaml 'HOME=/state/pi' \
  "compose gives gh a writable, persisted HOME for the git credential helper"
