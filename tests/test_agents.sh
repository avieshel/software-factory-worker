#!/usr/bin/env bash
# Verifies the factory agent instructions and the durable seed hook: the
# manual covers worktrees, wrapper usage, tests-before-PR and LESSONS.md memory;
# the image copies it to /opt/factory and the entrypoint seeds /work/AGENTS.md
# only when that file is missing. Both seed branches run against temp paths
# with PATH stubs, never touching the root-owned real paths.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

# shellcheck source=tests/helpers.sh
source tests/helpers.sh

agents=config/AGENTS.md
dockerfile=docker/Dockerfile
entrypoint=docker/entrypoint.sh

# --- instruction content --------------------------------------------------
for needle in \
  'git worktree add' \
  'agent/' \
  'never edit' \
  'main' \
  'gh wrapper' \
  'never print' \
  'tests pass' \
  'open a PR' \
  '/state/lessons/LESSONS.md' \
  'session start' \
  'After the task' \
  'append'
do
  assert_file_contains "$agents" "$needle" "AGENTS.md covers <$needle>"
done

# The bare path sat on the read-only root filesystem and was lost on restart.
assert_not_contains "$(cat "$agents")" '/state/LESSONS.md' \
  "AGENTS.md no longer points at the unmounted /state/LESSONS.md"

# --- image and entrypoint wiring -----------------------------------------
assert_file_contains "$dockerfile" \
  'COPY config/AGENTS.md /opt/factory/AGENTS.md' \
  "Dockerfile copies the manual into the image"
assert_file_contains "$entrypoint" \
  'if [ ! -f /work/AGENTS.md ] && [ -f /opt/factory/AGENTS.md ]; then' \
  "entrypoint guards the seed with a missing-destination check"
assert_file_contains "$entrypoint" \
  'cp /opt/factory/AGENTS.md /work/AGENTS.md' \
  "entrypoint copies the seed into /work"

# --- both seed branches, exercised on temp paths -------------------------
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/work" "$tmp/opt" "$tmp/bin"

# Rewrite only the two seed paths to temp locations; the rest of the
# entrypoint runs unchanged against stubs on PATH.
sed \
  -e "s#/work/AGENTS.md#$tmp/work/AGENTS.md#g" \
  -e "s#/opt/factory/AGENTS.md#$tmp/opt/AGENTS.md#g" \
  "$entrypoint" > "$tmp/entrypoint.sh"

cat > "$tmp/bin/pass" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' SEED_TEST_SENTINEL
EOF
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$tmp/bin/tmux" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$tmp/bin/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$tmp/bin/pass" "$tmp/bin/gh" "$tmp/bin/tmux" "$tmp/bin/sleep"
export PATH="$tmp/bin:$PATH"

printf 'SEED_CONTENT_SENTINEL\n' > "$tmp/opt/AGENTS.md"

# Branch 1: destination missing -> the manual is copied in.
rm -f "$tmp/work/AGENTS.md"
if ! bash "$tmp/entrypoint.sh" >"$tmp/run1.out" 2>&1; then
  printf 'FAIL: entrypoint (missing destination) exited nonzero: %s\n' \
    "$(cat "$tmp/run1.out")" >&2
  exit 1
fi
assert_file_contains "$tmp/work/AGENTS.md" 'SEED_CONTENT_SENTINEL' \
  "seed copies the manual when /work/AGENTS.md is missing"

# Branch 2: destination present -> the existing file is left untouched.
printf 'PREEXISTING_SENTINEL\n' > "$tmp/work/AGENTS.md"
if ! bash "$tmp/entrypoint.sh" >"$tmp/run2.out" 2>&1; then
  printf 'FAIL: entrypoint (existing destination) exited nonzero: %s\n' \
    "$(cat "$tmp/run2.out")" >&2
  exit 1
fi
assert_file_contains "$tmp/work/AGENTS.md" 'PREEXISTING_SENTINEL' \
  "seed preserves an existing /work/AGENTS.md"
work_content="$(cat "$tmp/work/AGENTS.md")"
assert_not_contains "$work_content" 'SEED_CONTENT_SENTINEL' \
  "seed does not overwrite an existing /work/AGENTS.md"
