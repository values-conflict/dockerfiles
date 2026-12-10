#!/usr/bin/env bash
set -Eeuo pipefail

repo='https://github.com/docker/sbx-releases'

arches=( amd64 arm64 )

# "git ls-remote" instead of the GitHub API, which is rate limited (and not always reachable)
tags="$(git ls-remote --tags --refs "$repo.git")"

version="$(jq <<<"$tags" --raw-input --raw-output --slurp '
	[
		split("\n")[]
		| capture("\trefs/tags/v(?<version>[0-9]+[.][0-9]+[.][0-9]+)$")?
		| .version
	]
	| sort_by(split(".") | map(tonumber))
	| last // error("no stable releases found!")
')"

echo "sbx: $version"

json="$(jq --null-input --arg version "$version" '{ version: $version, arches: {} }')"

for arch in "${arches[@]}"; do
	build="$(wget -qO- "$repo/releases/download/v$version/DockerSandboxes-linux-$arch.build.json")"

	json="$(jq <<<"$build" --argjson json "$json" --arg arch "$arch" '
		if .version != "v\($json.version)" or .os != "linux" or .arch != $arch then
			error("unexpected build metadata for \($arch): \(.)")
		else . end
		| (
			[ .artifacts[] | select(.name == "DockerSandboxes-linux-\($arch).tar.gz") ]
			| if length != 1 then
				error("expected exactly one tarball for \($arch)!")
			else .[0] end
		) as $tgz
		| $json
		| .arches[$arch] = { size: $tgz.size, sha256: $tgz.sha256 }
	')"
done

jq <<<"$json" --tab '.' > versions.json
