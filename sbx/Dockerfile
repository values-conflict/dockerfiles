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
ENV SBX_VERSION 0.50.1

RUN set -eux; \
	savedAptMark="$(apt-mark showmanual)"; \
	apt-get update; \
	apt-get install -y --no-install-recommends \
		wget \
	; \
	apt-get dist-clean; \
	\
	wget -O sbx.tgz "https://github.com/docker/sbx-releases/releases/download/v${SBX_VERSION}/DockerSandboxes-linux-amd64.tar.gz"; \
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
