#!/usr/bin/env bash
set -euo pipefail

# Pi is the only consumer of the Anthropic key. Export it into the process
# environment; never print, log, or persist the value. Before bootstrap the
# store is empty, so warn briefly and let Pi start without the key.
if api_key="$(pass show ai/anthropic 2>/dev/null)"; then
  export ANTHROPIC_API_KEY="$api_key"
else
  printf 'warning: Anthropic API key not configured yet; Pi starts without it\n' >&2
fi
unset api_key

# Task 5 supplies the seed source. Copy it into the workspace only on a fresh
# mount, and only when the source actually exists.
if [ ! -f /work/AGENTS.md ] && [ -f /opt/factory/AGENTS.md ]; then
  cp /opt/factory/AGENTS.md /work/AGENTS.md
fi

# `gh` is the pass-backed wrapper in the image, so git HTTPS authentication
# resolves the same token without writing it into git config. `gh auth
# setup-git` stores the credential helper in $HOME/.gitconfig; Compose sets
# HOME=/state/pi (a persisted rw mount) so it survives restarts.
#
# Distinguish "not bootstrapped yet" from a real setup-git failure: they need
# different responses. Check the token's presence without printing its value,
# and never abort the Pi session for either case.
if pass show github/token >/dev/null 2>&1; then
  if ! gh auth setup-git >/dev/null 2>&1; then
    printf 'warning: gh auth setup-git failed despite a configured token; git HTTPS auth is unavailable\n' >&2
  fi
else
  printf 'warning: GitHub token not configured yet; git HTTPS auth is unavailable\n' >&2
fi

# Attach-able interactive Pi session rooted in the workspace.
tmux new-session -d -s factory -c /work pi

# tini is PID 1; keep this process (and tmux) alive.
exec sleep infinity
