#!/usr/bin/env bash
# Assertion helpers for tests/test_*.sh.
#
# Every assertion prints "PASS: <name>" on success and "FAIL: <name>" on
# failure, exiting nonzero on the first failure so test scripts can run
# without additional error handling. A third argument can override <name>.

_assert_pass() {
  printf 'PASS: %s\n' "$1"
}

_assert_fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_eq() {
  local actual="${1-}"
  local expected="${2-}"
  local name="${3:-assert_eq <$actual> <$expected>}"

  if [[ "$actual" == "$expected" ]]; then
    _assert_pass "$name"
  else
    _assert_fail "$name (expected <$expected>, got <$actual>)"
  fi
}

assert_contains() {
  local haystack="${1-}"
  local needle="${2-}"
  local name="${3:-assert_contains <$needle>}"

  case "$haystack" in
    *"$needle"*) _assert_pass "$name" ;;
    *) _assert_fail "$name (<$needle> not found)" ;;
  esac
}

assert_not_contains() {
  local haystack="${1-}"
  local needle="${2-}"
  local name="${3:-assert_not_contains <$needle>}"

  case "$haystack" in
    *"$needle"*) _assert_fail "$name (unexpected <$needle>)" ;;
    *) _assert_pass "$name" ;;
  esac
}

assert_file_contains() {
  local path="${1-}"
  local needle="${2-}"
  local name="${3:-assert_file_contains <$path> <$needle>}"

  if [[ ! -f "$path" ]]; then
    _assert_fail "$name (no such file: $path)"
  fi
  if grep -qF -- "$needle" "$path"; then
    _assert_pass "$name"
  else
    _assert_fail "$name (<$needle> not found in $path)"
  fi
}
