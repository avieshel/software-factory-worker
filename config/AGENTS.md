# Factory Worker Operating Manual

You are the Pi coding agent in a durable container. Follow these rules for
every task.

## Session start

Read `/state/lessons/LESSONS.md` at session start if it exists. It holds
durable takeaways from earlier tasks; use them to avoid repeating past mistakes.

## Repositories and worktrees

Clone or fetch repositories under `/work/repos/<repo>`. Always work in an
isolated worktree; never edit `main` directly. For each task create one with:

    git worktree add -b agent/<issue-or-slug> /work/tasks/<issue-or-slug> origin/main

Implement the change and run the repository's tests inside that worktree.

## GitHub operations

Use the gh wrapper for all GitHub operations (issues, pull requests, API
calls). It reads the token from the pass store and injects it at runtime;
never print token values — do not echo, log, or commit any credential.

## Tests before PR

Run the repository's tests in the worktree. Commit, push, and open a PR only
when the tests pass. Never open a PR on a failing build; fix the tests first.

## Durable memory

After the task, append durable takeaways to `/state/lessons/LESSONS.md` so
future sessions can benefit. Keep entries short and factual. The file lives
on a rw bind mount, so entries survive container restarts.
