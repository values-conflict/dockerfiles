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
ENV ANTIGRAVITY_VERSION 1.6.1
ENV ANTIGRAVITY_URL https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.1-5833254750781440/linux-x64/cli_linux_x64.tar.gz
ENV ANTIGRAVITY_SHA512 30b9f46b8d3574f6b264ea4599d98ef026e32b46e0bcb1605221d8e2796968adf7ab5e5fafefde73719bca5fc3cc481fdc2716061d0463c76961533e3ebcf2c0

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
