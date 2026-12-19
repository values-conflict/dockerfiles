#!/usr/bin/env bash
set -Eeuo pipefail

repo='https://github.com/anomalyco/opencode'

# the tarball our Dockerfile uses
asset='opencode-linux-x64.tar.gz'

# "git ls-remote" instead of the GitHub API, which is rate limited (and not always reachable)
tags="$(git ls-remote --tags --refs "$repo.git")"

# only plain "vX.Y.Z" tags are releases of opencode itself (there are also "vscode-v*" tags, for example)
version="$(jq <<<"$tags" --raw-input --raw-output --slurp '
	[
		split("\n")[]
		| capture("\trefs/tags/v(?<version>[0-9]+[.][0-9]+[.][0-9]+)$")?
		| .version
	]
	| sort_by(split(".") | map(tonumber))
	| last // error("no releases found!")
')"

echo "opencode: $version"

# (if the tag exists but its release is not published yet, this fails, and the next run tries again)
sums="$(wget -qO- "$repo/releases/download/v$version/SHA256SUMS")"

jq <<<"$sums" --raw-input --slurp --tab --arg version "$version" --arg asset "$asset" '
	[
		split("\n")[]
		# (the separator is "  " for text mode and " *" for binary mode, as in "sha256sum")
		| capture("^(?<sha256>[0-9a-f]{64}) [ *](?<name>.+)$")?
		| select(.name == $asset)
	]
	| if length != 1 then
		error("expected exactly one \($asset) in SHA256SUMS, not \(length)!")
	else .[0] end
	| { version: $version, sha256: .sha256 }
' > versions.json
