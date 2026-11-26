.PHONY: test check-secrets verify-no-leaks build prepare bootstrap run e2e

test:
	bash tests/run.sh

check-secrets:
	gitleaks detect --source . --no-git --redact

# Operator-only: gitleaks plus image-history and container-log checks.
# Docker checks warn and skip when their artifacts do not exist yet.
verify-no-leaks:
	bash scripts/verify-no-leaks.sh

build:
	@if [ "$${MULTIARCH:-0}" = "1" ]; then \
		docker buildx build --platform linux/amd64,linux/arm64 \
			-t factory-worker:local --load -f docker/Dockerfile .; \
	else \
		docker build -t factory-worker:local -f docker/Dockerfile .; \
	fi

# Prepare the bind-mount sources as the image's non-root worker user. A
# throwaway root container resolves uid/gid inside the image (no hardcoding)
# and touches only the five Compose state mounts. /state/pi is also the
# persisted HOME where gh auth setup-git stores the git credential helper.
prepare:
	@docker run --rm -u root \
		-v ./state/work:/work:rw \
		-v ./state/pi:/state/pi:rw \
		-v ./state/gnupg:/state/gnupg:rw \
		-v ./state/password-store:/state/.password-store:rw \
		-v ./state/lessons:/state/lessons:rw \
		--entrypoint sh \
		factory-worker:local \
		-c 'uid=$$(id -u worker); gid=$$(id -g worker); \
		    mkdir -p /work /state/pi /state/gnupg /state/.password-store /state/lessons; \
		    chown -R "$${uid}:$${gid}" /work /state/pi /state/gnupg /state/.password-store /state/lessons; \
		    chmod 700 /state/gnupg /state/.password-store'

bootstrap: prepare
	@docker run --rm -it \
		-v ./state/work:/work:rw \
		-v ./state/pi:/state/pi:rw \
		-v ./state/gnupg:/state/gnupg:rw \
		-v ./state/password-store:/state/.password-store:rw \
		-v ./state/lessons:/state/lessons:rw \
		-e GNUPGHOME=/state/gnupg \
		-e PASSWORD_STORE_DIR=/state/.password-store \
		--entrypoint bash \
		factory-worker:local \
		-c "$$(cat scripts/bootstrap.sh)"

run: prepare
	docker compose up -d factory-worker

# Opt-in end-to-end check. Creates a throwaway local repo, then hands the
# task to a human at the Pi tmux session: v0 deliberately has no automation
# that picks up issues or merges PRs.
e2e:
	@if [ "$${RUN_E2E:-0}" != "1" ]; then \
		echo "e2e is opt-in: set RUN_E2E=1 to run it" >&2; \
		exit 1; \
	fi
	@bash tests/e2e/fixture-repo.sh
	@echo ""
	@echo "Fixture repo: $${FIXTURE_DIR:-state/work/fixture-repo} (the default is /work/fixture-repo in the container)."
	@echo "Adjust the paths below if you set FIXTURE_DIR. Attach to Pi:"
	@echo "  docker exec -it factory-worker tmux attach -t factory"
	@echo "Give Pi this task:"
	@echo "  Read /work/AGENTS.md. Work the issue in /work/fixture-repo/ISSUE.md:"
	@echo "  create worktree agent/issue-1 from main, make the change, run the tests,"
	@echo "  commit, push the branch, and open a PR. Append takeaways to /state/lessons/LESSONS.md."
	@echo "Verify manually: worktree agent/issue-1 exists; tests passed; branch pushed;"
	@echo "PR opened. Push/PR need a remote — add one to the throwaway repo first."
	@echo "Detach from Pi with Ctrl-b d."
