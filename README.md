# Factory Worker v0

Factory Worker is a single Docker container that runs the Pi coding agent with runtime-only, `pass`-backed credentials: a human attaches to a durable tmux session, describes a task (for example, a GitHub issue), and the agent works in an isolated git worktree, tests and commits its change, pushes it, and opens a pull request for review. The agent owns judgment while infrastructure owns durability and safety: no credentials are baked into the image, and repo guardrails (gitleaks, pre-commit hooks, CI) keep secrets out of commits.

## Scope of v0

A human starts every task by pasting a prompt into the Pi session, and a human reviews and merges every PR. **v0 has no auto-merge, no GitHub polling or automatic issue pickup, no specialist agents, and no messaging bridges.** Do not expect the container to wake up on its own, delegate to subagents, merge a PR, or accept a task from chat.

## Prerequisites

- Docker with the Compose v2 plugin (`docker compose`), and enough disk for the image.
- The `gh` CLI, logged in on the host (`gh auth login`) for reviewing PRs. Inside the container, `gh` is a wrapper that reads the token from `pass` at runtime — it never needs a token in an environment variable or config file.
- `gitleaks` (v8.30.1) on the host for `make check-secrets` and `make verify-no-leaks`.
- `make`, `bash`, and `git`.

## 1. Build the image

```bash
make build
# or, for a multi-arch image on a buildx-capable host:
MULTIARCH=1 make build
```

This builds `factory-worker:local` from `docker/Dockerfile`. No secret is passed as a build argument or copied into the image.

## 2. Bootstrap the secret store (once per state volume)

```bash
make bootstrap
```

`make bootstrap` first runs `prepare` to make the bind-mounted state directories writable by the image's `worker` user, then runs an interactive container. You will be prompted for:

1. A GPG key (`Factory Worker <worker@local>`) with no passphrase — v0 treats the `state/` volume as the trust boundary. An encryption subkey is added so `pass` can encrypt entries.
2. The Anthropic API key at a hidden `pass insert ai/anthropic` prompt.
3. A fine-grained, repo-scoped GitHub token at a hidden `pass insert github/token` prompt.

Type secrets only at those hidden prompts. They are never accepted as arguments, environment variables, build args, or files.

**Where secrets live:** the encrypted entries are in `state/password-store/` and the GPG key is in `state/gnupg/`. Both are bind-mounted into the container as `/state/.password-store` and `/state/gnupg`, and both are git-ignored. Neither is part of the image.

**How to rotate:** with the container running, re-enter the value in the same store:

```bash
docker exec -it factory-worker pass insert github/token
docker exec -it factory-worker pass insert ai/anthropic
docker compose restart factory-worker   # re-reads the API key at startup
```

The `gh` wrapper reads the token on every call, so a rotated GitHub token takes effect immediately; the Anthropic key is read by the entrypoint at container start, hence the restart. Revoke the old credential at its provider after rotating.

## 3. Start the worker

```bash
make run
```

`make run` runs `prepare` first (it resolves the image's worker uid/gid at runtime and fixes ownership of the five state mounts), then starts the detached Compose service `factory-worker`. On a fresh `state/work` mount, the entrypoint seeds `/work/AGENTS.md` from the operating manual copied into the image; an existing file is left untouched.

## 4. Attach and give Pi a task

```bash
docker exec -it factory-worker tmux attach -t factory
```

You land in a working Pi session rooted at `/work`. Example task prompt:

> Read `/work/AGENTS.md`. Work GitHub issue #12 in `acme/widget`: create a worktree `agent/12` from `origin/main`, implement the fix, run the repository's tests in that worktree, commit, push the branch, and open a PR summarizing the change. Append durable takeaways to `/state/lessons/LESSONS.md`.

Use `Ctrl-b d` to detach without stopping the session. Pi sessions live in `state/pi/sessions` and survive container restarts.

## 5. Checks

```bash
make test              # shell test suite; no Docker required
make check-secrets     # gitleaks scan of the working tree; also runs in CI
make verify-no-leaks   # gitleaks + docker history + docker logs
RUN_E2E=1 make e2e     # opt-in end-to-end fixture flow
```

- `make verify-no-leaks` scans tracked files with gitleaks, then checks `docker history factory-worker:local` and `docker logs factory-worker` for GitHub- and OpenAI-shaped tokens. If the image or container does not exist it prints a warning and skips that check; a gitleaks finding always fails. It is an operator/local check because CI has no built image or running container — CI runs `make test`, `make check-secrets`, and pre-commit only.
- `RUN_E2E=1 make e2e` creates a throwaway local repo at `state/work/fixture-repo` (set `FIXTURE_DIR` to override) containing one script, one passing test, and one `ISSUE.md`. It then prints the manual checklist: attach to Pi, ask it to work the issue in `agent/issue-1`, and confirm the worktree was created, tests passed, the branch was pushed, and a PR was opened. Pushing and opening a PR require a remote, which the local fixture does not create by default; add one if you want to exercise those steps. This flow never runs under `make test`.

## State layout

| Host path | Container path | Purpose |
| --- | --- | --- |
| `state/work/` | `/work` | repositories, worktrees, seeded `AGENTS.md` |
| `state/pi/` | `/state/pi` | Pi config and JSONL sessions |
| `state/gnupg/` | `/state/gnupg` | GPG keyring |
| `state/password-store/` | `/state/.password-store` | encrypted `pass` entries |
| `state/lessons/` | `/state/lessons` | durable `LESSONS.md` memory |

All five are git-ignored and preserved across container restarts. Compose also
sets `HOME=/state/pi` so `gh auth setup-git` persists its git credential
helper in `/state/pi/.gitconfig`; git HTTPS pushes keep working after a
restart. Before bootstrap, or if setup-git genuinely fails, the entrypoint
prints a distinct warning instead of aborting the Pi session.
