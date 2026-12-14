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
# https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/2.1.347/manifest.json
ENV CLAUDE_VERSION 2.1.347
ENV CLAUDE_SHA256 4e4eea994ca6eb684ac161b897e1871aa286d900b57cd7a0a813c96cdc394fb9
ENV CLAUDE_SIZE 313025280

RUN set -eux; \
	wget -O /claude "https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/$CLAUDE_VERSION/linux-x64/claude" --progress=dot:giga; \
	size="$(stat --format '%s' /claude)"; \
	[ "$size" = "$CLAUDE_SIZE" ]; \
	echo "$CLAUDE_SHA256 */claude" | sha256sum --strict --check -; \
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
