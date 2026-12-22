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
ENV OPENCODE_VERSION 2.6.7

RUN set -eux; \
	arch="$(dpkg --print-architecture)"; \
	case "$arch" in \
		'amd64') \
			asset='opencode-linux-x64.tar.gz'; \
			sha256='528ca8f31e1260ac12e3a1898227637fec5254fd0286f0b56dbe740b8ba87217'; \
			;; \
		'arm64') \
			asset='opencode-linux-arm64.tar.gz'; \
			sha256='0dfa90d9c80b232d017b6d14432306e47ed491eb9e99efdf2a8c2b4e261ee184'; \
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
