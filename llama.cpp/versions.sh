#!/usr/bin/env bash
set -Eeuo pipefail

repo='https://github.com/ggml-org/llama.cpp'

# "git ls-remote" instead of the GitHub API, which is rate limited (and not always reachable)
tags="$(git ls-remote --tags --refs "$repo.git")"

# only plain "vX.Y.Z" tags are releases (there are also thousands of "bNNNN" build tags, and odd ones like "v1.0.0-b12359-b1b770d")
version="$(jq <<<"$tags" --raw-input --raw-output --slurp '
	[
		split("\n")[]
		| capture("\trefs/tags/(?<tag>v[0-9]+[.][0-9]+[.][0-9]+)$")?
		| .tag
	]
	| sort_by(ltrimstr("v") | split(".") | map(tonumber))
	| last // error("no releases found!")
')"

echo "llama.cpp: $version"

jq --null-input --tab --arg version "$version" '{ version: $version }' > versions.json
