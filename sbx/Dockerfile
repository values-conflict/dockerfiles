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
ENV SBX_VERSION 0.57.0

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
			size='138441082'; \
			sha256='115ff8ba8d12d5fab74e82191ca21219acb34f203674c11f6eef71ed745c6089'; \
			;; \
		'arm64') \
			size='150229613'; \
			sha256='1de54a3b0beb65ab00305b995ac11255e50f9b761a23ee542f18e97319575e1c'; \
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
