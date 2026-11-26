.PHONY: test check-secrets build bootstrap run e2e

test:
	bash tests/run.sh

check-secrets:
	gitleaks detect --source . --no-git --redact

build:
	@echo "TODO: build is implemented in a later task" >&2
	@exit 1

bootstrap:
	@echo "TODO: bootstrap is implemented in a later task" >&2
	@exit 1

run:
	@echo "TODO: run is implemented in a later task" >&2
	@exit 1

e2e:
	@if [ "$${RUN_E2E:-0}" != "1" ]; then \
		echo "e2e is opt-in: set RUN_E2E=1 to run it" >&2; \
		exit 1; \
	fi
	@echo "TODO: e2e harness is implemented in a later task" >&2
	@exit 1
