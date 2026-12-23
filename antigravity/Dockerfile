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
ENV ANTIGRAVITY_VERSION 1.6.3
ENV ANTIGRAVITY_URL https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.3-6436761342181376/linux-x64/cli_linux_x64.tar.gz
ENV ANTIGRAVITY_SHA512 f54007ef7aaafea36535459780c4450f86bf37c402503a87d880363645400eab63fda19fcf2deb55e451bbf901968ece1590e648a91e43be3ac072314ce1104f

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
