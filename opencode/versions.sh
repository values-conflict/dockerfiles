#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/../.lib/git.sh"

repo='https://github.com/anomalyco/opencode'

# the tarball our Dockerfile uses (its checksum is in the release's SHA256SUMS)
asset='SHA256SUMS'
tarball='opencode-linux-x64.tar.gz'

# a tag can exist (sometimes forever) without a published release, so this is the newest one whose release has its SHA256SUMS
hook_sha256() {
	local sha256
	sha256="$(jq <<<"$asset_body" --raw-input --slurp --raw-output --arg tarball "$tarball" '
		[
			split("\n")[]
			# (the separator is "  " for text mode and " *" for binary mode, as in "sha256sum")
			| capture("^(?<sha256>[0-9a-f]{64}) [ *](?<name>.+)$")?
			| select(.name == $tarball)
			| .sha256
		]
		| if length != 1 then
			error("expected exactly one \($tarball) in SHA256SUMS, not \(length)!")
		else .[0] end
	')" || exit "$?"
	extra="$(jq --null-input --compact-output --arg sha256 "$sha256" '{ $sha256 }')" || exit "$?"
}

# "git ls-remote" instead of the GitHub API, which is rate limited (and not always reachable)
tags="$(git_tag_versions "$repo.git")"
candidates="$(git_tag_candidates "$tags")"
picked="$(versions_pick opencode hook_release-asset hook_sha256 <<<"$candidates")"

jq <<<"$picked" --tab '{ version, sha256 }' > versions.json.new
mv -f versions.json.new versions.json
