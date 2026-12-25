#
# NOTE: THIS DOCKERFILE IS GENERATED VIA "apply-templates.sh"
#
# PLEASE DO NOT EDIT IT DIRECTLY.
#

FROM node:26-trixie-slim

RUN set -eux; \
	apt-get update; \
	apt-get install -y --no-install-recommends \
		ca-certificates \
	; \
	if grep -q bookworm /etc/os-release; then \
		rm -rf /var/lib/apt/lists/*; \
	else \
		apt-get dist-clean; \
	fi

# shut *up* about updates, npm
RUN npm config set update-notifier false

# TODO if pi doesn't find fd and rg at startup, it'll download them, so we should pre-download them

# https://github.com/earendil-works/pi/releases
# https://www.npmjs.com/package/@earendil-works/pi-coding-agent?activeTab=versions
# https://pi.dev/api/latest-version
# (https://github.com/earendil-works/pi/blob/a5afc3f171e422e08a2ccc342827719f9952f38a/packages/coding-agent/src/utils/version-check.ts#L4)
ENV PI_VERSION 1.12.0
# TODO swap to downloading/installing the Bun standalone version?

RUN set -eux; \
	npm install -g --ignore-scripts "@earendil-works/pi-coding-agent@$PI_VERSION"; \
	npm cache clean --force; \
	pi --version

COPY docker-entrypoint.sh /usr/local/bin/
ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["pi"]

# how tainon grafts this image into another one (see .bin/tainon.md)
LABEL xyz.tianon.vc.tainon.graft '[ "/usr/local" ]'
