# Factory Worker v0 — Design

Date: 2026-11-25
Status: approved for spec-writing (brainstorming); implementation plan pending

## Context and goal

Build the smallest useful "AI software factory worker": one Docker container, running
the Pi coding agent, with access to scoped credentials so it can take a task, make a
code change in an isolated git worktree, and open a pull request for human review.

The design principle is that **the agent owns judgment; infrastructure owns durability
and safety**. No control-plane framework, no task state machine, no specialist fleet in
v0. Capabilities are added later as real upgrades, not rewrites.

Deployment target: any Docker host (Linux VPS or Raspberry Pi). Multi-arch image,
amd64 + arm64. All intelligence comes from a model API; no local inference.

## Goals (v0)

1. `make build` produces an image with **no secrets in any layer**.
2. `make bootstrap` interactively stores credentials in an encrypted `pass` store.
3. `make run` starts a container with a durable, attachable Pi session.
4. A human can `docker exec -it factory-worker tmux attach -t factory`, describe a
   task (e.g. a GitHub issue), and have Pi create a worktree, implement, test, commit,
   push, and open a PR.
5. Pi retains cross-task context via a plain `LESSONS.md` file.
6. GitHub and AI credentials are never exposed in prompts or logs; `gh`/`git` obtain
   them at call time via wrappers backed by `pass`.

## Non-goals (v0)

GitHub issue polling/webhooks, task queue or state machine, risk tiers/auto-merge,
specialist sub-agents, Matrix/Slack/Telegram integration, web UI, SQLite or vector
search, audit event DB, budget enforcement, stale-worktree reaper, GPG passphrase.

## Architecture

```
node:22-bookworm-slim (multi-arch), non-root user "worker"
  + git, gh (pinned), gnupg, pass, tmux, tini, openssh-client, jq, ca-certificates

entrypoint (tini):
  ANTHROPIC_API_KEY=$(pass show ai/anthropic)   # configured provider key, Pi process only
  tmux new-session -d -s factory -c /work "pi"  # durable, attachable
  exec sleep infinity

volumes (host paths, declared in docker-compose.yml):
  /work                      repos + per-task worktrees        (rw)
  /state/pi                  Pi config + JSONL sessions        (rw)
  /state/gnupg               GPG homedir (contains private key)(rw)
  /state/.password-store     encrypted pass store              (rw)
```

Pi is pinned to a specific npm version (v0 target: `@mariozechner/pi-coding-agent@0.73.1`). Telemetry and update checks are disabled
(`PI_TELEMETRY=0`, `PI_SKIP_VERSION_CHECK=1`) so a headless container stays quiet.
Pi's config/session dirs point at `/state/pi` via `PI_CODING_AGENT_DIR` and
`PI_CODING_AGENT_SESSION_DIR`, so sessions survive container replacement.

Pi loads `/work/AGENTS.md`, which contains the factory operating instructions and
points at `/state/LESSONS.md`. Repo-local `AGENTS.md` files are loaded automatically
when Pi works inside a cloned repo.

## Secrets: bootstrap and runtime

**Secrets never enter the image.** Build args, build-time GitHub Secrets, and copied
secret files are all out. The image contains no credentials of any kind.

### Bootstrap (once, interactive)

`make bootstrap` runs a one-off container with a TTY:

```sh
gpg --batch --quick-generate-key "Factory Worker <worker@local>" ed25519 sign 0
pass init <fingerprint>
pass insert ai/anthropic
pass insert github/token
```

`pass insert` uses hidden input, so values are never echoed or written to shell
history. Only ciphertext is written to the volumes. The GPG key has **no passphrase**
in v0; the `/state` volume is the trust boundary. Losing the volume means re-running
bootstrap. Adding a passphrase later requires `gpg-preset-passphrase` at container
start; deferred.

### Runtime injection

- `/usr/local/bin/gh` is a wrapper; the real binary is `gh-real`. The wrapper does
  `GH_TOKEN="$(pass show github/token)" exec /usr/local/bin/gh-real "$@"`. Pi calls
  `gh` normally and never sees the token.
- Git HTTPS auth uses `gh auth setup-git`, so `git` delegates to the same wrapper.
  v0 uses HTTPS + fine-grained PAT, not an SSH deploy key.
- The model API key is read from `pass` by the entrypoint and exported **only** into
  Pi's process. Pi needs it to call the model API; this is an accepted limitation.
- Wrappers never use `set -x` and never print credential values. `.dockerignore`
  excludes host secret files from the build context.
- GitHub PAT must be fine-grained and limited to the repos the worker may touch.

## Task flow (v0)

1. Human attaches to the tmux session and gives Pi a task, typically `Work GitHub
   issue <n> in <repo>`.
2. Pi uses the `gh` wrapper to read the issue and repo context.
3. Pi fetches the repo (HTTPS clone cached under `/work/repos/<repo>`) and creates
   `git worktree add -b agent/<issue> /work/tasks/<issue> origin/main`.
4. Pi plans, implements, and tests inside that worktree. It never edits `main`.
5. Pi commits, pushes the branch, and opens a PR with a summary and test evidence.
6. Human reviews and merges on GitHub. No auto-merge in v0.
7. Pi appends durable takeaways (conventions, pitfalls, decisions) to
   `/state/LESSONS.md` for the next task.

## Worktree policy

- One worktree per task, branched from fresh `origin/main`.
- Branch naming: `agent/<issue-or-slug>`.
- Worktree path recorded implicitly by directory name; cleanup is manual in v0
  (`git worktree remove` on the host after PR resolution). A reaper is deferred.
- Do not share `node_modules` or other build output between worktrees; package-manager
  caches may be shared, keyed by lockfile hash. A worktree isolates files, not env
  vars, ports, or credentials.

## Memory and search

- Pi's native JSONL sessions in `/state/pi/sessions` give within-task continuity.
- `/state/LESSONS.md` is read at session start (via `/work/AGENTS.md`) and appended
  after a completed task: this is the v0 "memory" and "lessons learned" mechanism.
- Search is Pi's built-in `grep`/`find`/`ls` tools. SQLite + FTS5 and embeddings are
  deferred until there is enough accumulated memory to justify them.

## Security posture

- Non-root container user; no Docker socket mounted; no privileged mode.
- Read-only filesystem where practical; writable paths are `/work`, the `/state`
  subdirectories, and ephemeral `/tmp` (GPG sockets).
- No credentials in image layers, build args, shell history, or logs.
- Fine-grained, repo-scoped PAT; rotate by re-running `pass insert github/token`.
- Image dependencies pinned where reasonable (Pi version, gh version).

## Acceptance criteria

1. `make build` succeeds on amd64 and arm64; `docker history` shows no secret values.
2. After `make bootstrap`, `pass show github/token` returns the stored token and
   `gh auth status` succeeds through the wrapper.
3. After `make run`, `docker exec -it factory-worker tmux attach -t factory` lands in
   a working Pi session.
4. On a fixture repo with a test issue, Pi completes the full flow: worktree created,
   tests run, branch pushed, PR opened with a summary.
5. Restarting the container preserves Pi sessions, GPG key, and pass store.
6. `LESSONS.md` is updated after a task.
7. No secret value appears in `docker logs`, Pi output, or committed files in the
   fixture repo.

## Deferred to later slices

Durable task queue + GitHub polling, risk-tiered autonomy, plan-review gate,
specialist agents (testing/security), audit events and status API, budget caps,
FTS5/vector memory, messaging bridges, worktree reaper, GPG passphrase support.
