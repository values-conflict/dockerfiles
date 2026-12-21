#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/../.lib/git.sh"

repo='https://github.com/docker/sbx-releases'

# bashbrew architecture => Debian architecture (what the Dockerfile sees from "dpkg --print-architecture", and what sbx names its files for)
declare -A dpkgArches=(
	[amd64]='amd64'
	[arm64v8]='arm64'
)

# a tag can exist without a published release, so this is the newest one whose release has build metadata for every architecture
hook_arches() {
	local arch dpkgArch build json='{}'
	for arch in $(printf '%s\n' "${!dpkgArches[@]}" | sort); do
		dpkgArch="${dpkgArches[$arch]}"
		release_text "DockerSandboxes-linux-$dpkgArch.build.json" build || return 1
		json="$(jq <<<"$build" -c --argjson json "$json" --arg arch "$arch" --arg dpkgArch "$dpkgArch" --arg version "$version" '
			if .version != "v\($version)" or .os != "linux" or .arch != $dpkgArch then
				error("unexpected build metadata for \($arch): \(.)")
			else . end
			| (
				[ .artifacts[] | select(.name == "DockerSandboxes-linux-\($dpkgArch).tar.gz") ]
				| if length != 1 then
					error("expected exactly one tarball for \($arch)!")
				else .[0] end
			) as $tgz
			| $json
			| .[$arch] = { $dpkgArch, size: $tgz.size, sha256: $tgz.sha256 }
		')" || exit "$?"
	done
	extra="$(jq <<<"$json" -c '{ arches: . }')" || exit "$?"
}

# "git ls-remote" instead of the GitHub API, which is rate limited (and not always reachable)
tags="$(git_tag_versions "$repo.git")"
candidates="$(git_tag_candidates "$tags")"
picked="$(versions_pick sbx hook_arches <<<"$candidates")"

jq <<<"$picked" --tab '{ version, arches }' > versions.json.new
mv -f versions.json.new versions.json
