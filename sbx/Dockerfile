#
# NOTE: THIS DOCKERFILE IS GENERATED VIA "apply-templates.sh"
#
# PLEASE DO NOT EDIT IT DIRECTLY.
#

FROM debian:trixie-slim

RUN set -eux; \
	apt-get update; \
	apt-get install -y --no-install-recommends \
		ca-certificates \
		e2fsprogs \
# libsailor.so dlopen()s these for the host-side X11 compositor ("sbx create --display")
		libx11-6 \
		libx11-xcb1 \
		libxcb1 \
		libxcursor1 \
		libxi6 \
		libxkbcommon-x11-0 \
		libxkbcommon0 \
	; \
	apt-get dist-clean

ENV PATH $PATH:/opt/sbx

# https://github.com/docker/sbx-releases/releases
ENV SBX_VERSION 0.56.0

RUN set -eux; \
	savedAptMark="$(apt-mark showmanual)"; \
	apt-get update; \
	apt-get install -y --no-install-recommends \
		wget \
	; \
	apt-get dist-clean; \
	\
	arch="$(dpkg --print-architecture)"; \
	case "$arch" in \
		'amd64') \
			size='121581438'; \
			sha256='4fae2e0517af832b9a202ca1d26fa59292ee58be312559cc9b2225e29b455ed8'; \
			;; \
		'arm64') \
			size='132901105'; \
			sha256='a4d4bd73f543b4e1a31804f3c48569c51311aebeec94eb72096d98fc68ff6985'; \
			;; \
		*) echo >&2 "error: unsupported architecture: $arch"; exit 1 ;; \
	esac; \
	\
	wget -O sbx.tgz "https://github.com/docker/sbx-releases/releases/download/v${SBX_VERSION}/DockerSandboxes-linux-$arch.tar.gz"; \
	[ "$(stat --format '%s' sbx.tgz)" = "$size" ]; \
	echo "$sha256 *sbx.tgz" | sha256sum --strict --check -; \
	mkdir -p /opt/sbx; \
	tar -xvf sbx.tgz --strip-components=1 --directory /opt/sbx docker-sbx; \
	rm sbx.tgz; \
	\
	apt-mark auto '.*' > /dev/null; \
	[ -z "$savedAptMark" ] || apt-mark manual $savedAptMark > /dev/null; \
	apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false; \
	\
	sbx version

COPY sbx-daemon-stop-entrypoint.sh /usr/local/bin/

CMD ["sbx"]
