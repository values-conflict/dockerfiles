#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/../.lib/git.sh"

repo='https://github.com/ggml-org/llama.cpp'

# "git ls-remote" instead of the GitHub API, which is rate limited (and not always reachable)
# (there are also thousands of "bNNNN" build tags, and odd ones like "v1.0.0-b12359-b1b770d", none of which are releases)
tags="$(git_tag_versions "$repo.git")"
candidates="$(git_tag_candidates "$tags")"
picked="$(versions_pick llama.cpp <<<"$candidates")"

# (our Dockerfile builds for x86-64-v3)
jq <<<"$picked" --tab '{ version: .tag, arches: { amd64: {} } }' > versions.json.new
mv -f versions.json.new versions.json
