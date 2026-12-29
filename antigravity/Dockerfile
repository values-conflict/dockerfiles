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

# download antigravity in a separate stage so we get slightly better cache as we add more packages to the final image
FROM base AS antigravity

# https://antigravity.google/cli/install.sh
# https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_amd64.json
# https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests/linux_arm64.json
ENV ANTIGRAVITY_VERSION 1.6.5
ENV ANTIGRAVITY_URL https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.5-6320729260687360/linux-x64/cli_linux_x64.tar.gz
ENV ANTIGRAVITY_SHA512 3b9749fb83e1b10b22aa168449467d417b216a1dac595d574453f86c7f8022c46004381f9d5bf8898b44dd5bbc6cbacc9abc3c4b338dbcafb02f4962f36bb1f8

RUN set -eux; \
	wget -O /antigravity.tgz "$ANTIGRAVITY_URL" --progress=dot:giga; \
	echo "$ANTIGRAVITY_SHA512 */antigravity.tgz" | sha512sum --strict --check -; \
	tar -xvf /antigravity.tgz -C /usr/local/bin antigravity; \
	rm /antigravity.tgz; \
	antigravity --version

FROM base

COPY --from=antigravity /usr/local/bin/antigravity /usr/local/bin/
# smoke test
RUN antigravity --version

COPY docker-entrypoint.sh /usr/local/bin/
ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["antigravity"]

# how tainon grafts this image into another one (see .bin/tainon.md)
LABEL xyz.tianon.vc.tainon.graft '[ "/usr/local/bin/antigravity", "/usr/local/bin/docker-entrypoint.sh" ]'
