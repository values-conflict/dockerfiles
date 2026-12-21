#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/../.lib/git.sh"

repo='https://github.com/01mf02/jaq'

# bashbrew architecture => Debian architecture (what the Dockerfile sees from "dpkg --print-architecture") and Rust target triple (what jaq names its binaries for)
arches='{
	"amd64": { "dpkgArch": "amd64", "target": "x86_64-unknown-linux-gnu" },
	"arm64v8": { "dpkgArch": "arm64", "target": "aarch64-unknown-linux-gnu" }
}'

# jaq publishes no checksums of its own, so we use the SHA-256 digest GitHub records for every release asset
# a tag can exist without a published release (or with its binaries not uploaded yet), so this is the newest one that has a binary for every architecture
hook_arches() {
	local release
	release_api release || return 1

	extra="$(jq <<<"$release" -c --argjson arches "$arches" '
		.assets as $assets
		| $arches
		| map_values(
			. as $arch
			| . + { asset: (first($assets[] | select(.name == "jaq-\($arch.target)")) // null) }
		)
		| if any(.[]; .asset == null) then
			empty
		else
			{
				arches: map_values(
					.asset.digest as $digest
					| if ($digest // "" | startswith("sha256:")) then
						del(.asset) + { sha256: ($digest | ltrimstr("sha256:")) }
					else
						error("no sha256 digest for \(.asset.name)!")
					end
				),
			}
		end
	')" || exit "$?"

	if [ -z "$extra" ]; then
		echo >&2 "$repo: $tag is missing a binary for at least one architecture"
		return 1
	fi
}

# "git ls-remote" for the versions, because it is not rate limited (the API is only used for the one release we are looking at)
tags="$(git_tag_versions "$repo.git")"
candidates="$(git_tag_candidates "$tags")"
picked="$(versions_pick jaq hook_arches <<<"$candidates")"

jq <<<"$picked" --tab '{ jaq: { version, arches } }' > versions.json.new
mv -f versions.json.new versions.json
