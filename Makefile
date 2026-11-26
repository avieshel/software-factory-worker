.PHONY: test check-secrets build bootstrap run e2e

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

bootstrap:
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

run:
	docker compose up -d factory-worker

e2e:
	@if [ "$${RUN_E2E:-0}" != "1" ]; then \
		echo "e2e is opt-in: set RUN_E2E=1 to run it" >&2; \
		exit 1; \
	fi
	@echo "TODO: e2e harness is implemented in a later task" >&2
	@exit 1
