FROM node:22-bookworm-slim

ARG GH_VERSION=2.103.3

# Runtime-only credentials: nothing in this image is a secret. The worker
# reads tokens from the mounted pass store when a process actually needs one.
RUN set -eu; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      git gnupg pass tmux tini jq curl ca-certificates openssh-client xz-utils; \
    rm -rf /var/lib/apt/lists/*; \
    case "${TARGETARCH:-amd64}" in \
      amd64) gh_arch=linux_amd64 ;; \
      arm64) gh_arch=linux_arm64 ;; \
      *) echo "unsupported TARGETARCH: ${TARGETARCH:-}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL \
      "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_${gh_arch}.tar.gz" \
      -o /tmp/gh.tar.gz; \
    tar -xzf /tmp/gh.tar.gz -C /tmp; \
    install -m 0755 "/tmp/gh_${GH_VERSION}_${gh_arch}/bin/gh" /usr/local/bin/gh-real; \
    rm -rf /tmp/gh.tar.gz "/tmp/gh_${GH_VERSION}_${gh_arch}"

RUN npm install -g @mariozechner/pi-coding-agent@0.73.1

COPY config/AGENTS.md /opt/factory/AGENTS.md
COPY docker/bin/gh-wrapper /usr/local/bin/gh
COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/gh /usr/local/bin/entrypoint.sh

RUN groupadd --system worker \
 && useradd --system --gid worker --create-home --home-dir /home/worker worker

ENV PI_TELEMETRY=0 \
    PI_SKIP_VERSION_CHECK=1 \
    PI_CODING_AGENT_DIR=/state/pi \
    PI_CODING_AGENT_SESSION_DIR=/state/pi/sessions \
    GNUPGHOME=/state/gnupg

WORKDIR /work

USER worker

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
