#!/usr/bin/env bash
# Creates a throwaway local git repo for the opt-in end-to-end flow.
# This script is invoked only by `RUN_E2E=1 make e2e`; tests/run.sh matches
# tests/test_*.sh at the top level only, so it never runs under `make test`.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fixture_dir="${FIXTURE_DIR:-$root/state/work/fixture-repo}"

if [[ -e "$fixture_dir" ]]; then
  printf 'fixture directory already exists: %s\n' "$fixture_dir" >&2
  printf 'remove it or set FIXTURE_DIR to a different path\n' >&2
  exit 1
fi

mkdir -p "$fixture_dir/tests"
cd "$fixture_dir"

cat > README.md <<'EOF'
# Fixture repository

A throwaway local repository used by the Factory Worker end-to-end check.
It is intentionally trivial: one script, one passing test, and one open issue.
EOF

cat > app.sh <<'EOF'
#!/usr/bin/env bash
printf 'fixture app: v1\n'
EOF
chmod +x app.sh

cat > tests/test_app.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'fixture test: PASS\n'
exit 0
EOF
chmod +x tests/test_app.sh

cat > ISSUE.md <<'EOF'
# Issue: print v2

Change `app.sh` so it prints `fixture app: v2`.

Acceptance criteria:
- `bash tests/test_app.sh` still exits 0.
EOF

git init -q
git add README.md app.sh tests/test_app.sh ISSUE.md
git -c user.name='Factory Worker Fixture' \
    -c user.email='fixture@local' \
    commit -q -m 'chore: seed fixture repository'

printf 'Fixture repo created: %s\n' "$fixture_dir"
if [[ "$fixture_dir" == "$root/state/work/fixture-repo" ]]; then
  printf 'Inside the container this path is /work/fixture-repo.\n'
fi
