#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/../.lib/git.sh"

repo='https://github.com/anomalyco/opencode'

# the checksums of everything in a release are in its SHA256SUMS
asset='SHA256SUMS'

# bashbrew architecture => Debian architecture (what the Dockerfile sees from "dpkg --print-architecture") and the tarball
arches='{
	"amd64": { "dpkgArch": "amd64", "asset": "opencode-linux-x64.tar.gz" },
	"arm64v8": { "dpkgArch": "arm64", "asset": "opencode-linux-arm64.tar.gz" }
}'

# a tag can exist (sometimes forever) without a published release, so this is the newest one whose release has its SHA256SUMS
hook_arches() {
	extra="$(jq <<<"$asset_body" --raw-input --slurp --compact-output --argjson arches "$arches" '
		[
			split("\n")[]
			# (the separator is "  " for text mode and " *" for binary mode, as in "sha256sum")
			| capture("^(?<sha256>[0-9a-f]{64}) [ *](?<name>.+)$")?
		] as $sums
		| {
			arches: (
				$arches
				| map_values(
					. as $arch
					| [ $sums[] | select(.name == $arch.asset) ]
					| if length != 1 then
						error("expected exactly one \($arch.asset) in SHA256SUMS, not \(length)!")
					else $arch + { sha256: .[0].sha256 } end
				)
			),
		}
	')" || exit "$?"
}

# "git ls-remote" instead of the GitHub API, which is rate limited (and not always reachable)
tags="$(git_tag_versions "$repo.git")"
candidates="$(git_tag_candidates "$tags")"
picked="$(versions_pick opencode hook_release-asset hook_arches <<<"$candidates")"

jq <<<"$picked" --tab '{ version, arches }' > versions.json.new
mv -f versions.json.new versions.json
