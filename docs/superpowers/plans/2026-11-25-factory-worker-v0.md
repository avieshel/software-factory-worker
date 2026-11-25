# Factory Worker v0 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a multi-arch Docker image running the Pi coding agent with runtime-only, `pass`-backed credentials, so a human can hand it a task and get a tested PR from an isolated worktree.

**Architecture:** A thin image (Node + Pi + git/gh + pass/gnupg + tmux) with no secrets baked in. A one-off interactive bootstrap writes encrypted secrets to a volume; runtime wrappers inject them per process. A plain `AGENTS.md` + `LESSONS.md` supply instructions and memory. Repo hygiene (gitleaks, pre-commit, CI) prevents accidental key leakage.

**Tech Stack:** Docker / Docker Compose, Bash, `pass` + GPG, GitHub CLI, npm Pi agent, gitleaks, pre-commit, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-11-25-factory-worker-v0-design.md`

## Global Constraints

- Pi version: `@mariozechner/pi-coding-agent@0.73.1` (pinned).
- Base image: `node:22-bookworm-slim`; build for `linux/amd64` and `linux/arm64`.
- GitHub CLI version: `2.103.3` (pinned via `ARG GH_VERSION`).
- Container user: non-root `worker`; no Docker socket; no privileged mode.
- Writable mounts only: `/work`, `/state/pi`, `/state/gnupg`, `/state/.password-store`, ephemeral `/tmp`.
- Pi config/session dirs: `PI_CODING_AGENT_DIR=/state/pi`, `PI_CODING_AGENT_SESSION_DIR=/state/pi/sessions`.
- Telemetry flags: `PI_TELEMETRY=0`, `PI_SKIP_VERSION_CHECK=1`.
- tmux session name: `factory`, started in `/work`.
- GPG key: `ed25519`, no passphrase, uid `Factory Worker <worker@local>`.
- GitHub auth: HTTPS + fine-grained PAT; PAT obtained through the `gh` wrapper only.
- Worktree branch naming: `agent/<issue-or-slug>`; agent never edits `main` directly.
- No credential, key, or secret value may appear in image layers, build args, shell history, logs, or committed files.
- Test entry points: `make test` (all `tests/test_*.sh`) and `make check-secrets` (gitleaks over working tree).

## Review Focus

- **Real-looking key pasted into a doc/test/fixture and committed** → expected: gitleaks blocks the commit and CI. Task 1 test `test_repo_hygiene.sh` asserts hooks + CI; Task 6 `scripts/verify-no-leaks.sh` asserts tracked-file scan.
- **Wrapper or entrypoint prints a credential (`set -x`, `echo`, debug output)** → expected: no secret value in stdout/stderr. Task 4 `tests/test_runtime.sh` asserts no `set -x`, no token echo, and stub-based output check.
- **Container restart loses sessions or pass store** → expected: config/session dirs and all state mounts are persistent and writable. Task 2 `tests/test_image_config.sh` asserts env vars and compose mount modes; Task 4 runtime test asserts env exports.
- **GPG cannot write to its homedir (read-only mount)** → expected: `/state/gnupg` is rw and bootstrap generates the key there. Task 2 compose assertion + Task 3 `tests/test_bootstrap.sh`.
- **Agent edits `main`, or opens a PR with failing tests** → expected: worktree-only work and tests-before-PR are explicit instructions, verified on a fixture repo. Task 5 `tests/test_agents.sh`; Task 6 opt-in `make e2e`.

---

## File Structure

```
.gitignore                       ignored local state and secret files
.dockerignore                    keeps secrets/state out of build context
.pre-commit-config.yaml          gitleaks + private-key + YAML/whitespace hooks
.github/workflows/ci.yml         runs make test and secret scan
Makefile                         build/bootstrap/run/test/check-secrets/e2e targets
README.md                        setup and operating runbook
compose.yaml                     image, volumes, env, tmux entrypoint
docker/Dockerfile                pinned multi-arch image
docker/entrypoint.sh             reads API key from pass, starts tmux, stays alive
docker/bin/gh-wrapper            injects GH_TOKEN from pass, execs gh-real
config/AGENTS.md                 factory operating instructions for Pi
scripts/bootstrap.sh             one-off interactive GPG/pass setup (--dry-run for tests)
scripts/verify-no-leaks.sh       scans tracked files, image history, and logs
tests/helpers.sh                 shell assertion helpers
tests/run.sh                     runs all tests/test_*.sh
tests/test_repo_hygiene.sh       ignores/hooks/CI assertions
tests/test_image_config.sh       Dockerfile + compose assertions
tests/test_bootstrap.sh          bootstrap command assertions
tests/test_runtime.sh            wrapper + entrypoint behavior with stubs
tests/test_agents.sh             AGENTS.md + seeding assertions
tests/test_verify_no_leaks.sh    leak-check script assertions
tests/e2e/fixture-repo.sh        creates throwaway local git repo (opt-in e2e)
```

---

### Task 1: GitHub repo and secret-leak guardrails

**Files:**
- Create: `.gitignore`, `.dockerignore`, `.pre-commit-config.yaml`, `.github/workflows/ci.yml`, `tests/helpers.sh`, `tests/run.sh`, `tests/test_repo_hygiene.sh`
- Modify: `README.md` (create skeleton), `Makefile` (create initial targets)

**Interfaces:**
- Consumes: nothing (first task).
- Produces: `make test` runs every `tests/test_*.sh` via `tests/run.sh` and fails on first error. `make check-secrets` runs `gitleaks detect --source . --no-git --redact` and fails on findings. Helpers: `assert_eq <actual> <expected>`, `assert_contains <haystack> <needle>`, `assert_not_contains <haystack> <needle>`, `assert_file_contains <path> <needle>` — each prints `PASS/FAIL: <name>` and exits nonzero on failure.

- [ ] **Step 1: Write the failing test**

Create `tests/test_repo_hygiene.sh` with assertions that:
  - `.gitignore` contains each of `.env`, `*.pem`, `*.key`, `.password-store/`, `state/`
  - `.dockerignore` contains each of `.git`, `.env`, `state/`, `*.pem`, `*.key`
  - `.pre-commit-config.yaml` contains `gitleaks`, `detect-private-key`, `check-added-large-files`
  - `.github/workflows/ci.yml` contains `make test` and `make check-secrets`
  - `Makefile` defines targets `test`, `check-secrets`, `build`, `bootstrap`, `run`, `e2e`

Use `assert_file_contains` from `tests/helpers.sh`.

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/test_repo_hygiene.sh`
Expected: FAIL with "no such file" for the first missing file.

- [ ] **Step 3: Create the hygiene files**

`.gitignore`: ignore `.env`, `.env.*`, `*.pem`, `*.key`, `*.p12`, `.password-store/`, `state/`, `work/`, `.DS_Store`, `node_modules/`.
`.dockerignore`: ignore `.git`, `.github`, `.env*`, `*.pem`, `*.key`, `state/`, `work/`, `docs/`, `tests/`, `node_modules/`.
`.pre-commit-config.yaml`: use `pre-commit/pre-commit-hooks` rev `v5.0.0` with hooks `trailing-whitespace`, `end-of-file-fixer`, `check-yaml`, `check-added-large-files`, `detect-private-key`; use `gitleaks/gitleaks` rev `v8.30.1` with hook `gitleaks`.
`.github/workflows/ci.yml`: on push/PR, checkout, `make test`, `make check-secrets`, and `pre-commit run --all-files`.
`Makefile`: define the six targets; `test` runs `bash tests/run.sh`; `check-secrets` runs `gitleaks detect --source . --no-git --redact`; `e2e` is a guarded target that errors unless `RUN_E2E=1`.
`tests/helpers.sh` and `tests/run.sh`: implement the helper interface above; `run.sh` globs `tests/test_*.sh` and runs each with `bash`, stopping at first failure. Create `README.md` with a one-paragraph project description.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/test_repo_hygiene.sh`
Expected: PASS for every assertion.

- [ ] **Step 5: Create the GitHub repository**

Run: `gh repo create avieshel/software-factory-worker --private --source=/Users/avieshel/dev/software-factory-worker --remote=origin --push`
Expected: repo created at `github.com/avieshel/software-factory-worker`; `gh repo view avieshel/software-factory-worker` succeeds. If the remote already exists, skip creation and verify with `gh repo view` instead.

- [ ] **Step 6: Verify hooks and commit**

Run: `pre-commit install && pre-commit run --all-files`
Expected: all hooks pass (fix any whitespace/YAML issues it reports, then re-run).
Run: `git add -A && git commit -m "chore: repo hygiene and secret-leak guardrails"`
Expected: commit created; gitleaks hook does not report findings.

---

### Task 2: Multi-arch image and Compose wiring

**Files:**
- Create: `docker/Dockerfile`, `compose.yaml`, `tests/test_image_config.sh`
- Modify: `Makefile` (implement `build`, `run`)

**Interfaces:**
- Consumes: `Makefile` targets from Task 1.
- Produces: `make build` builds `factory-worker:local` for `linux/amd64,linux/arm64` when `MULTIARCH=1`, otherwise host arch. `make run` starts the `factory-worker` Compose service detached. `compose.yaml` mounts exactly: `./state/work:/work`, `./state/pi:/state/pi`, `./state/gnupg:/state/gnupg`, `./state/password-store:/state/.password-store`.

- [ ] **Step 1: Write the failing test**

Create `tests/test_image_config.sh` asserting:
  - `docker/Dockerfile` contains `FROM node:22-bookworm-slim`, `ARG GH_VERSION=2.103.3`, `@mariozechner/pi-coding-agent@0.73.1`, `PI_TELEMETRY=0`, `PI_SKIP_VERSION_CHECK=1`, `USER worker`
  - `docker/Dockerfile` does **not** contain `ARG .*KEY`, `ARG .*TOKEN`, `ARG .*SECRET`, or `COPY .*\.env`
  - `compose.yaml` contains `factory-worker:local`, all four mount targets above with `rw` semantics, `PI_CODING_AGENT_DIR=/state/pi`, `read_only: true`, and a `tmpfs` entry for `/tmp`

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/test_image_config.sh`
Expected: FAIL on the first missing Dockerfile assertion.

- [ ] **Step 3: Implement the Dockerfile and Compose file**

`docker/Dockerfile`: multi-stage-free single stage from `node:22-bookworm-slim`; `ARG GH_VERSION=2.103.3`; install `git gnupg pass tmux tini jq curl ca-certificates openssh-client xz-utils` via apt; download `gh` release tarball for `TARGETARCH` (`amd64`→`linux_amd64`, `arm64`→`linux_arm64`) and install the binary as `/usr/local/bin/gh-real`; `npm install -g @mariozechner/pi-coding-agent@0.73.1`; create non-root `worker`; copy `docker/bin/gh-wrapper` to `/usr/local/bin/gh` and `docker/entrypoint.sh` to `/usr/local/bin/entrypoint.sh`; set telemetry env; `USER worker`; `ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]`. Do not copy any host secret or state file into the image.

`compose.yaml`: service `factory-worker`, `build` with `context: .` and `dockerfile: docker/Dockerfile`, `image: factory-worker:local`, `restart: unless-stopped`, the four bind mounts above, `stdin_open: true`, `tty: true`, `read_only: true`, `tmpfs: ['/tmp']`, and the PI env vars. Do not pass secrets as Compose `environment` entries.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/test_image_config.sh`
Expected: PASS for all assertions.

- [ ] **Step 5: Verify the image builds**

Run: `make build`
Expected: image `factory-worker:local` exists (`docker image inspect factory-worker:local` succeeds). Run `docker history factory-worker:local --no-trunc` and confirm no token/key values appear.

- [ ] **Step 6: Commit**

```bash
git add docker/Dockerfile compose.yaml Makefile tests/test_image_config.sh
git commit -m "feat: multi-arch worker image and compose wiring"
```

---

### Task 3: Interactive secret bootstrap

**Files:**
- Create: `scripts/bootstrap.sh`, `tests/test_bootstrap.sh`
- Modify: `Makefile` (implement `bootstrap`)

**Interfaces:**
- Consumes: `make bootstrap` target, Compose mount paths from Task 2.
- Produces: `bash scripts/bootstrap.sh --dry-run` prints the exact commands without executing them; without `--dry-run` it runs them interactively. Secrets are only ever entered through `pass insert` prompts. `make bootstrap` runs it in a TTY container using the same volumes as `make run`.

- [ ] **Step 1: Write the failing test**

Create `tests/test_bootstrap.sh` asserting `bash scripts/bootstrap.sh --dry-run` output contains:
  - `gpg --batch --quick-generate-key`
  - `Factory Worker <worker@local>`
  - `pass init`
  - `pass insert ai/anthropic`
  - `pass insert github/token`

And asserting the script source contains none of: `pass insert .*\$1`, `GH_TOKEN=`, `ANTHROPIC_API_KEY=`, `--build-arg`, `--secret`.

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/test_bootstrap.sh`
Expected: FAIL — script does not exist.

- [ ] **Step 3: Implement `scripts/bootstrap.sh`**

Use `set -euo pipefail`. Define `KEY_UID='Factory Worker <worker@local>'`. In real mode: run `gpg --batch --quick-generate-key "$KEY_UID" ed25519 sign 0`, capture the fingerprint with `gpg --fingerprint --with-colons "$KEY_UID"`, run `pass init <fingerprint>`, then `pass insert ai/anthropic` and `pass insert github/token` (interactive hidden input). In `--dry-run` mode, print those same commands to stdout and execute nothing. Accept no secret values as arguments or environment variables. `make bootstrap` runs the script inside the worker image with `-it` and the Compose volumes, using an overridden entrypoint of `bash`.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/test_bootstrap.sh`
Expected: PASS for all assertions.

- [ ] **Step 5: Manually verify real bootstrap with throwaway values**

Run: `make bootstrap`, enter two throwaway strings at the prompts, then `docker run --rm ... pass show github/token` using the same volume mounts.
Expected: the throwaway string is returned and is stored encrypted (the file under `state/password-store/` does not contain it in plaintext). Delete the throwaway entries afterwards with `pass rm`.

- [ ] **Step 6: Commit**

```bash
git add scripts/bootstrap.sh tests/test_bootstrap.sh Makefile
git commit -m "feat: interactive pass/GPG bootstrap"
```

---

### Task 4: Runtime wrappers and entrypoint

**Files:**
- Create: `docker/bin/gh-wrapper`, `docker/entrypoint.sh`, `tests/test_runtime.sh`

**Interfaces:**
- Consumes: `pass show github/token` and `pass show ai/anthropic` from Task 3.
- Produces: `gh-wrapper` sets `GH_TOKEN` from `pass` and execs `/usr/local/bin/gh-real "$@"`. `entrypoint.sh` exports `ANTHROPIC_API_KEY` from `pass` for Pi only, starts tmux session `factory` in `/work`, then blocks. Both scripts contain no `set -x` and never print credential values.

- [ ] **Step 1: Write the failing test**

Create `tests/test_runtime.sh` that builds a temp dir with stub executables `pass`, `gh-real`, and `tmux` on `PATH`:
  - stub `pass` prints `TEST_TOKEN_SENTINEL` for `show github/token` and `TEST_API_SENTINEL` for `show ai/anthropic`
  - stub `gh-real` writes its received `GH_TOKEN` to a file
  - stub `tmux` writes its arguments to a file
Assertions:
  - running `gh-wrapper issue view 12` causes the stub to record `GH_TOKEN=TEST_TOKEN_SENTINEL`; wrapper stdout/stderr do not contain either sentinel
  - running `entrypoint.sh` exports `ANTHROPIC_API_KEY=TEST_API_SENTINEL` into the Pi process environment (assert via a stub `pi` that writes the var to a file) and calls tmux with `new-session`, `-d`, `-s`, `factory`, `-c`, `/work`
  - `entrypoint.sh` invokes `gh auth setup-git` through the wrapper so git HTTPS auth also resolves the token from `pass`
  - source of both scripts contains no `set -x`, no `echo "$GH_TOKEN"`, no `echo "$ANTHROPIC_API_KEY"`

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/test_runtime.sh`
Expected: FAIL — wrapper does not exist.

- [ ] **Step 3: Implement the wrapper and entrypoint**

`docker/bin/gh-wrapper`: `#!/usr/bin/env bash`, `set -euo pipefail`, `export GH_TOKEN="$(pass show github/token)"`, `exec /usr/local/bin/gh-real "$@"`.
`docker/entrypoint.sh`: `#!/usr/bin/env bash`, `set -euo pipefail`; if `pass show ai/anthropic` succeeds, export it as `ANTHROPIC_API_KEY`; seed `/work/AGENTS.md` from `/opt/factory/AGENTS.md` when missing (Task 5 will create that source); run `gh auth setup-git` via the wrapper so git HTTPS credentials come from the same `pass`-backed token; start `tmux new-session -d -s factory -c /work pi`; then `exec sleep infinity`. Never echo or log secret values.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/test_runtime.sh`
Expected: PASS for all assertions.

- [ ] **Step 5: Verify in the real container**

Run: `make run && docker exec -it factory-worker tmux attach -t factory`
Expected: an interactive Pi session starts; `docker logs factory-worker` contains no secret values.

- [ ] **Step 6: Commit**

```bash
git add docker/bin/gh-wrapper docker/entrypoint.sh tests/test_runtime.sh
git commit -m "feat: runtime secret wrappers and attachable Pi session"
```

---

### Task 5: Factory instructions and durable memory

**Files:**
- Create: `config/AGENTS.md`, `tests/test_agents.sh`
- Modify: `docker/Dockerfile` (copy `config/AGENTS.md` to `/opt/factory/AGENTS.md`), `docker/entrypoint.sh` (seeding already referenced in Task 4)

**Interfaces:**
- Consumes: entrypoint seeding hook from Task 4.
- Produces: `/work/AGENTS.md` in the running container, containing the worktree policy, tests-before-PR rule, wrapper usage, and `LESSONS.md` memory instructions.

- [ ] **Step 1: Write the failing test**

Create `tests/test_agents.sh` asserting `config/AGENTS.md` contains:
  - `git worktree add` and `agent/`
  - "never edit" and `main`
  - `gh` wrapper reference and "never print" tokens
  - run tests before opening a PR
  - `/state/LESSONS.md` read at start and appended after a task

Also assert `docker/Dockerfile` copies `config/AGENTS.md` to `/opt/factory/AGENTS.md`, and `docker/entrypoint.sh` seeds `/work/AGENTS.md` only when it is missing (guard with `if [ ! -f ... ]`).

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/test_agents.sh`
Expected: FAIL — `config/AGENTS.md` does not exist.

- [ ] **Step 3: Write the agent instructions**

`config/AGENTS.md`: concise factory operating manual. Required rules: read `/state/LESSONS.md` at session start; use the `gh` wrapper for all GitHub operations and never print token values; clone/fetch repos under `/work/repos/<repo>`; create a worktree with `git worktree add -b agent/<issue-or-slug> /work/tasks/<issue-or-slug> origin/main`; never edit the `main` branch directly; implement and run the repo's tests in the worktree; commit, push, and open a PR only when tests pass; append durable takeaways to `/state/LESSONS.md` after the task.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/test_agents.sh`
Expected: PASS for all assertions.

- [ ] **Step 5: Verify seeding in the container**

Run: `make build && make run && docker exec factory-worker test -f /work/AGENTS.md`
Expected: exit 0, and editing the file inside the container then restarting the container preserves the edit.

- [ ] **Step 6: Commit**

```bash
git add config/AGENTS.md docker/Dockerfile docker/entrypoint.sh tests/test_agents.sh
git commit -m "feat: factory agent instructions and lessons memory"
```

---

### Task 6: Leak verification, end-to-end check, and runbook

**Files:**
- Create: `scripts/verify-no-leaks.sh`, `tests/test_verify_no_leaks.sh`, `tests/e2e/fixture-repo.sh`
- Modify: `README.md`, `Makefile` (implement `e2e`)

**Interfaces:**
- Consumes: all previous tasks.
- Produces: `make verify-no-leaks` scans tracked files with gitleaks, checks `docker history factory-worker:local` for token-shaped strings, and checks `docker logs factory-worker` for sentinel values. `make e2e` runs the fixture-repo flow only when `RUN_E2E=1`.

- [ ] **Step 1: Write the failing test**

Create `tests/test_verify_no_leaks.sh` asserting `scripts/verify-no-leaks.sh` source contains:
  - `gitleaks detect`
  - `docker history`
  - `docker logs`
  - a nonzero exit when a finding is present

Create `tests/e2e/fixture-repo.sh` (not part of `make test`) that creates a local git repo with one file, one passing test script, and one open "issue" description file.

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/test_verify_no_leaks.sh`
Expected: FAIL — script does not exist.

- [ ] **Step 3: Implement leak verification and e2e scaffolding**

`scripts/verify-no-leaks.sh`: `set -euo pipefail`; run `gitleaks detect --source . --no-git --redact`; run `docker history factory-worker:local --no-trunc` and fail if it matches `gh[pousr]_[A-Za-z0-9]{20,}` or `sk-[A-Za-z0-9]{20,}`; run `docker logs factory-worker` and fail on the same patterns; print a short PASS summary. Add `verify-no-leaks` to the `Makefile`.

`tests/e2e/fixture-repo.sh`: create `$FIXTURE_DIR` with `README.md`, `app.sh`, `tests/test_app.sh` (exits 0), and `ISSUE.md` describing a trivial change; `git init`, commit. Add `e2e` target that checks `RUN_E2E=1`, runs the fixture script, then instructs the operator to attach to Pi and execute the task manually, checking: worktree `agent/<issue>` created, tests passed, branch pushed, PR opened.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash tests/test_verify_no_leaks.sh`
Expected: PASS for all assertions.

- [ ] **Step 5: Run the full suite and leak check**

Run: `make test && make check-secrets && make verify-no-leaks`
Expected: all succeed with zero findings.

- [ ] **Step 6: Complete the README runbook**

README sections: prerequisites (Docker, gh logged in, gitleaks), `make build`, `make bootstrap` (what you will be prompted for, where secrets are stored, how to rotate), `make run`, `docker exec -it factory-worker tmux attach -t factory`, example task prompt, `make test`, `make check-secrets`, `make verify-no-leaks`, opt-in `RUN_E2E=1 make e2e`, and explicit note that v0 has no auto-merge, polling, or specialist agents.

- [ ] **Step 7: Commit**

```bash
git add scripts/verify-no-leaks.sh tests/test_verify_no_leaks.sh tests/e2e/fixture-repo.sh README.md Makefile
git commit -m "feat: leak verification, e2e scaffold, and runbook"
```
