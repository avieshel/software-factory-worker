#!/usr/bin/env bash
# Verifies repo hygiene guardrails: ignore rules, secret-scan hooks, CI and
# the Makefile entry points shared by the rest of the test suite.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

# shellcheck source=tests/helpers.sh
source tests/helpers.sh

for needle in '.env' '*.pem' '*.key' '.password-store/' 'state/'; do
  assert_file_contains .gitignore "$needle"
done

for needle in '.git' '.env' 'state/' '*.pem' '*.key'; do
  assert_file_contains .dockerignore "$needle"
done

for needle in gitleaks detect-private-key check-added-large-files; do
  assert_file_contains .pre-commit-config.yaml "$needle"
done

for needle in 'make test' 'make check-secrets'; do
  assert_file_contains .github/workflows/ci.yml "$needle"
done

for target in test check-secrets build bootstrap run e2e; do
  assert_file_contains Makefile "$target:" "Makefile defines target <$target>"
done
