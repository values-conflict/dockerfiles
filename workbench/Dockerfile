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
