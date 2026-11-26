#!/usr/bin/env bash
# Runs every tests/test_*.sh file, stopping at the first failure.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

shopt -s nullglob
tests=(tests/test_*.sh)

if (( ${#tests[@]} == 0 )); then
  echo "FAIL: no tests match tests/test_*.sh" >&2
  exit 1
fi

for test_file in "${tests[@]}"; do
  echo "==> $test_file"
  if ! bash "$test_file"; then
    echo "FAIL: $test_file" >&2
    exit 1
  fi
done

echo "All ${#tests[@]} test file(s) passed."
