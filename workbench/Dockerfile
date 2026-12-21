#
# NOTE: THIS DOCKERFILE IS GENERATED VIA "apply-templates.sh"
#
# PLEASE DO NOT EDIT IT DIRECTLY.
#

FROM debian:trixie-slim

RUN set -eux; \
	apt-get install --update -y --no-install-recommends \
		bzip2 \
		ca-certificates \
		curl \
		file \
		gawk \
		git \
		jq \
		wget \
		xxd \
		\
# C deps
		autoconf automake libtool \
		g++ \
		gcc \
		libc6-dev \
		make \
		pkg-config \
		\
		libseccomp-dev \
	; \
	apt-get dist-clean

# relocating Go is fine (it finds GOROOT relative to its own binary), so it lives in /opt like any other add-on package
COPY --from=golang /usr/local/go /opt/go
ENV PATH /opt/go/bin:$PATH
RUN go version

# https://github.com/01mf02/jaq/releases
ENV JAQ_VERSION 3.2.0

RUN set -eux; \
	arch="$(dpkg --print-architecture)"; \
	case "$arch" in \
		'amd64') \
			target='x86_64-unknown-linux-gnu'; \
			sha256='6582748a780154f2db96856bf97a075bb38357769d3462c8ab8dfc514cb415e0'; \
			;; \
		'arm64') \
			target='aarch64-unknown-linux-gnu'; \
			sha256='9c2d8d8958413f4c8a6e13bcecf9ed70c719f6ba22deb36f1960ed5b8b999e60'; \
			;; \
		*) echo >&2 "error: unsupported architecture: $arch"; exit 1 ;; \
	esac; \
	\
	wget -O /usr/local/bin/jaq "https://github.com/01mf02/jaq/releases/download/v${JAQ_VERSION}/jaq-$target"; \
	echo "$sha256 */usr/local/bin/jaq" | sha256sum --strict --check -; \
	chmod +x /usr/local/bin/jaq; \
	jaq --version
