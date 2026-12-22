#
# NOTE: THIS DOCKERFILE IS GENERATED VIA "apply-templates.sh"
#
# PLEASE DO NOT EDIT IT DIRECTLY.
#

# a separate "base" stage so we can update Debian easily across all our stages in one place
FROM debian:trixie-slim AS base

# common deps we need regardless
RUN set -eux; \
	apt-get update; \
	apt-get install -y --no-install-recommends \
		ca-certificates \
		wget \
	; \
	if grep -q bookworm /etc/os-release; then \
		rm -rf /var/lib/apt/lists/*; \
	else \
		apt-get dist-clean; \
	fi

# download claude in a separate stage so we get slightly better cache as we add more packages to the final image
FROM base AS claude

# https://claude.ai/install.sh
# https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/latest
# https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/2.1.356/manifest.json
ENV CLAUDE_VERSION 2.1.356

RUN set -eux; \
	arch="$(dpkg --print-architecture)"; \
	case "$arch" in \
		'amd64') \
			platform='linux-x64'; \
			size='326394544'; \
			sha256='556830751c7013615cc6a1effdffc6fa8b6f7e851ac618426c58cc319fff68bc'; \
			;; \
		'arm64') \
			platform='linux-arm64'; \
			size='350611016'; \
			sha256='2efbdee23bb8df854289dd31c3a52cb898038fc076142d737e514508b56842b2'; \
			;; \
		*) echo >&2 "error: unsupported architecture: $arch"; exit 1 ;; \
	esac; \
	\
	wget -O /claude "https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/$CLAUDE_VERSION/$platform/claude" --progress=dot:giga; \
	[ "$(stat --format '%s' /claude)" = "$size" ]; \
	echo "$sha256 */claude" | sha256sum --strict --check -; \
	chmod +x /claude

FROM base

# disable the auto-updater
# https://www.schemastore.org/claude-code-settings.json#:~:text=DISABLE_AUTOUPDATER
ENV DISABLE_AUTOUPDATER 1
# disable the installation checker (which will complain about our system-installed claude 🙃)
ENV DISABLE_INSTALLATION_CHECKS 1
# https://github.com/anthropics/claude-code/issues/17289#issuecomment-3906140556

COPY --from=claude /claude /usr/local/bin/
# smoke test
RUN setpriv --clear-groups --no-new-privs --reuid 1024 --regid=1024 claude --version

COPY docker-entrypoint.sh /usr/local/bin/
ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["claude"]

# how tainon grafts this image into another one (see .bin/tainon.md)
LABEL xyz.tianon.vc.tainon.graft '[ "/usr/local/bin/claude", "/usr/local/bin/docker-entrypoint.sh" ]'
