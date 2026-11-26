.PHONY: test check-secrets build prepare bootstrap run e2e

test:
	bash tests/run.sh

check-secrets:
	gitleaks detect --source . --no-git --redact

build:
	@if [ "$${MULTIARCH:-0}" = "1" ]; then \
		docker buildx build --platform linux/amd64,linux/arm64 \
			-t factory-worker:local --load -f docker/Dockerfile .; \
	else \
		docker build -t factory-worker:local -f docker/Dockerfile .; \
	fi

# Prepare the bind-mount sources as the image's non-root worker user. A
# throwaway root container resolves uid/gid inside the image (no hardcoding)
# and touches only the four Compose state mounts.
prepare:
	@docker run --rm -u root \
		-v ./state/work:/work:rw \
		-v ./state/pi:/state/pi:rw \
		-v ./state/gnupg:/state/gnupg:rw \
		-v ./state/password-store:/state/.password-store:rw \
		--entrypoint sh \
		factory-worker:local \
		-c 'uid=$$(id -u worker); gid=$$(id -g worker); \
		    mkdir -p /work /state/pi /state/gnupg /state/.password-store; \
		    chown -R "$${uid}:$${gid}" /work /state/pi /state/gnupg /state/.password-store; \
		    chmod 700 /state/gnupg /state/.password-store'

bootstrap: prepare
	@docker run --rm -it \
		-v ./state/work:/work:rw \
		-v ./state/pi:/state/pi:rw \
		-v ./state/gnupg:/state/gnupg:rw \
		-v ./state/password-store:/state/.password-store:rw \
		-e GNUPGHOME=/state/gnupg \
		-e PASSWORD_STORE_DIR=/state/.password-store \
		--entrypoint bash \
		factory-worker:local \
		-c "$$(cat scripts/bootstrap.sh)"

run: prepare
	docker compose up -d factory-worker

e2e:
	@if [ "$${RUN_E2E:-0}" != "1" ]; then \
		echo "e2e is opt-in: set RUN_E2E=1 to run it" >&2; \
		exit 1; \
	fi
	@echo "TODO: e2e harness is implemented in a later task" >&2
	@exit 1
