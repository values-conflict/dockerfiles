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
ENV ANTIGRAVITY_VERSION 1.6.2
ENV ANTIGRAVITY_URL https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.2-5702762789470208/linux-x64/cli_linux_x64.tar.gz
ENV ANTIGRAVITY_SHA512 97ce6d696c04f8cc871a92097c043e0f9d092298963a7ec2af8d9b5f72d83dc2b62ebb067fbf2ab8d4d06bbabb91408504dbfd24f93f557fd39d40088cdae971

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
