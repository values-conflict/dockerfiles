#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/../.lib/fetch.sh"

bucket='https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases'

# bashbrew architecture => Debian architecture (what the Dockerfile sees from "dpkg --print-architecture") and the manifest's name for the (glibc) build
arches='{
	"amd64": { "dpkgArch": "amd64", "platform": "linux-x64" },
	"arm64v8": { "dpkgArch": "arm64", "platform": "linux-arm64" }
}'

version="$(fetch "$bucket/latest")"

echo "claude: $version"

manifest="$(fetch "$bucket/$version/manifest.json")"

jq <<<"$manifest" --tab --argjson arches "$arches" '
	.platforms as $platforms
	| . + {
		arches: (
			$arches
			| map_values(
				. + (
					$platforms[.platform] // error("no \(.platform) in the manifest!")
					| { size, sha256: .checksum }
				)
			)
		),
	}
' > versions.json.new
mv -f versions.json.new versions.json
