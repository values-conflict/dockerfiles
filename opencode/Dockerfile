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

# download opencode in a separate stage so we get slightly better cache as we add more packages to the final image
FROM base AS opencode

# https://github.com/anomalyco/opencode/releases
# (ignore "latest.json", "latest.yml", "latest-linux.yml", etc - they're all about the .deb files which are insane)
ENV OPENCODE_VERSION 2.6.6

RUN set -eux; \
	arch="$(dpkg --print-architecture)"; \
	case "$arch" in \
		'amd64') \
			asset='opencode-linux-x64.tar.gz'; \
			sha256='66c939505a2f03124afbe472501be419ab12c41458563ae09932c8bc6aa5072e'; \
			;; \
		'arm64') \
			asset='opencode-linux-arm64.tar.gz'; \
			sha256='503b9673ef2d38ff0ac9253388b9eb51a239d7d11af2fc8388d9872e0a67bba2'; \
			;; \
		*) echo >&2 "error: unsupported architecture: $arch"; exit 1 ;; \
	esac; \
	\
	wget -O opencode.tgz "https://github.com/anomalyco/opencode/releases/download/v${OPENCODE_VERSION}/$asset" --progress=dot:giga; \
	echo "$sha256 *opencode.tgz" | sha256sum --strict --check -; \
	tar --extract --verbose --file opencode.tgz opencode; \
	rm opencode.tgz; \
	test -x /opencode

FROM base

COPY --from=opencode /opencode /usr/local/bin/
# smoke test
RUN set -eux; \
	uid='1234'; \
	gid='5678'; \
	home='/tmp/opencode-smoke-test-home'; \
	install \
		--directory \
		--owner "$uid" \
		--group "$gid" \
		"$home" \
	; \
	setpriv \
		--clear-groups \
		--no-new-privs \
		--reuid "$uid" \
		--regid "$gid" \
		env -i PATH="$PATH" HOME="$home" \
		opencode --version \
	; \
	find "$home" -ls; \
	rm -rf "$home"

COPY docker-entrypoint.sh /usr/local/bin/
ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["opencode"]

# how tainon grafts this image into another one (see .bin/tainon.md)
LABEL xyz.tianon.vc.tainon.graft '[ "/usr/local/bin/opencode", "/usr/local/bin/docker-entrypoint.sh" ]'
