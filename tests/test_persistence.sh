#!/usr/bin/env bash
# Behavioural persistence test for the two paths that must survive a container
# restart: the durable LESSONS.md and the git credential helper that
# `gh auth setup-git` writes under $HOME.
#
# A throwaway "container root" is rebuilt between runs. Its only writable
# paths are the rw bind mounts parsed from compose.yaml (emulated with
# symlinks to a host-side state directory); every other path is discarded to
# simulate a fresh container over the same host state. The writes are real:
# `printf >>` for the lesson and `git config --global` for the credential
# helper. No Docker daemon is needed.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

# shellcheck source=tests/helpers.sh
source tests/helpers.sh

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# --- Derive the contract from the real config files -------------------------
# <host source under ./state> <container rw mount target>, one per line.
mounts="$(sed -n 's/^[[:space:]]*-[[:space:]]*\.\/state\/\([^:]*\):\([^:]*\):rw[[:space:]]*$/\1 \2/p' compose.yaml)"
if [[ -z "$mounts" ]]; then
  printf 'FAIL: compose.yaml declares no ./state rw bind mounts\n' >&2
  exit 1
fi

home_path="$(sed -n 's/^[[:space:]]*-[[:space:]]*HOME=\([^[:space:]]*\)[[:space:]]*$/\1/p' compose.yaml | head -1)"
if [[ -z "$home_path" ]]; then
  printf 'FAIL: compose.yaml does not set HOME\n' >&2
  exit 1
fi

lessons_path="$(grep -oE '/state/[A-Za-z0-9_./-]*LESSONS\.md' config/AGENTS.md | sort -u)"
if [[ "$(printf '%s\n' "$lessons_path" | grep -c .)" != '1' ]]; then
  printf 'FAIL: AGENTS.md must name exactly one LESSONS.md path, got: %s\n' \
    "$lessons_path" >&2
  exit 1
fi

mounted() {
  local path="$1" src target
  while read -r src target; do
    if [[ "$path" == "$target" || "$path" == "$target/"* ]]; then
      return 0
    fi
  done <<< "$mounts"
  return 1
}

# Map a container path onto its host bind-mount source path.
host_path_for() {
  local path="$1" src target rest
  while read -r src target; do
    if [[ "$path" == "$target" || "$path" == "$target/"* ]]; then
      rest="${path#"$target"}"
      printf '%s%s\n' "$host_state/$src" "$rest"
      return 0
    fi
  done <<< "$mounts"
  return 1
}

# A path outside every rw mount would be lost on restart — that is the bug
# this test exists to catch, so fail early with a clear message if it returns.
if ! mounted "$lessons_path"; then
  printf 'FAIL: AGENTS.md lessons path %s is not on an rw bind mount\n' \
    "$lessons_path" >&2
  exit 1
fi
if ! mounted "$home_path"; then
  printf 'FAIL: compose HOME %s is not on an rw bind mount\n' "$home_path" >&2
  exit 1
fi

# --- The emulated container ------------------------------------------------
host_state="$tmp/host-state"
mkdir -p "$host_state"

# new_container <root> — discard any previous root and map only the compose
# rw mounts onto the persistent host state.
new_container() {
  local container="$1" src target
  rm -rf "$container"
  mkdir -p "$container"
  while read -r src target; do
    mkdir -p "$host_state/$src"
    mkdir -p "$container$(dirname "$target")"
    ln -s "$host_state/$src" "$container$target"
  done <<< "$mounts"
}

lesson_one='LESSON_ONE_PERSISTENCE_SENTINEL'
lesson_two='LESSON_TWO_PERSISTENCE_SENTINEL'
helper_value='test-credential-helper'

# run_task <container> <lesson> — one container lifetime: set up the git
# credential helper exactly where gh auth setup-git writes it, and append a
# durable takeaway at the path Pi reads from AGENTS.md.
run_task() {
  local container="$1" lesson="$2"
  (
    export HOME="$container$home_path"
    export XDG_CONFIG_HOME="$container/.config"
    export GIT_CONFIG_NOSYSTEM=1
    git config --global credential.https://github.com.helper "$helper_value"
    printf '%s\n' "$lesson" >> "$container$lessons_path"
  )
}

# --- First container: writes land on the host-side bind mount sources ------
run1="$tmp/container-run1"
new_container "$run1"
run_task "$run1" "$lesson_one"

host_lessons="$(host_path_for "$lessons_path")"
if [[ ! -f "$host_lessons" ]]; then
  printf 'FAIL: lesson append did not reach the host bind-mount source: %s\n' \
    "$host_lessons" >&2
  exit 1
fi
assert_file_contains "$host_lessons" "$lesson_one" \
  "task append reaches the host-side lessons bind mount"

host_gitconfig="$(host_path_for "$home_path/.gitconfig")"
if [[ ! -f "$host_gitconfig" ]]; then
  printf 'FAIL: credential helper did not reach the host-side HOME mount: %s\n' \
    "$host_gitconfig" >&2
  exit 1
fi
assert_file_contains "$host_gitconfig" "$helper_value" \
  "git credential helper lands on the persisted HOME bind mount"

# --- Simulated restart: new container root, same host state ----------------
run2="$tmp/container-run2"
new_container "$run2"

assert_file_contains "$run2$lessons_path" "$lesson_one" \
  "restarted container reads the earlier lesson at session start"
helper_after_restart="$(
  HOME="$run2$home_path" XDG_CONFIG_HOME="$run2/.config" \
  GIT_CONFIG_NOSYSTEM=1 git config --global --get credential.https://github.com.helper
)"
assert_eq "$helper_after_restart" "$helper_value" \
  "restarted container still has the git credential helper from HOME"

run_task "$run2" "$lesson_two"
assert_file_contains "$host_lessons" "$lesson_one" \
  "lesson from the first container survives a restart and a second append"
assert_file_contains "$host_lessons" "$lesson_two" \
  "lesson appended after restart is written to the same bind mount"

# --- Negative control: an unmounted path must NOT survive ------------------
# Reverting AGENTS.md to a bare /state/LESSONS.md would write into the
# container's ephemeral root. Prove the harness detects that loss.
legacy_path='/state/LESSONS.md'
run3="$tmp/container-run3"
new_container "$run3"
printf '%s\n' 'UNMOUNTED_LESSON_SENTINEL' >> "$run3$legacy_path"
if [[ ! -f "$run3$legacy_path" ]]; then
  printf 'FAIL: negative control did not write to the ephemeral path\n' >&2
  exit 1
fi
run4="$tmp/container-run4"
new_container "$run4"
if [[ -e "$run4$legacy_path" ]]; then
  printf 'FAIL: an unmounted path unexpectedly survived the restart\n' >&2
  exit 1
fi
if [[ -e "$host_state/LESSONS.md" ]]; then
  printf 'FAIL: an unmounted path leaked into the persistent host state\n' >&2
  exit 1
fi
printf 'PASS: unmounted legacy lesson path is lost on restart (control)\n'
