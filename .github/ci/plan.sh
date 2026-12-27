#!/usr/bin/env bash
set -Eeuo pipefail

# usage: [ONLY='dir ...'] plan.sh [base-commit]
# prints { strategy, identities } for whatever HEAD builds differently than base-commit (everything, without one)
# ONLY further limits that to the named directories

dir="$(readlink -ve "$BASH_SOURCE")"
dir="$(dirname "$dir")"

source "$dir/../../.lib/err.sh"

base="${1:-}"
if [ -n "$base" ]; then
	base="$(git rev-parse --verify "$base^{commit}")"
	# if the CI itself changed, everything needs to be tested again
	if ! git diff --quiet "$base" HEAD -- ':(top).github/ci' ':(top).github/workflows/ci.yml' ':(top).test'; then
		echo >&2 'CI changes detected, planning everything'
		base=
	fi
fi

# (separate assignments, so that a failing discovery stops us right here with its own error)
sources="$("$dir/discover.sh" HEAD)"
baseSources='{}'
if [ -n "$base" ]; then
	# (only what changed matters here, not what is built, so no registry is asked)
	baseSources="$("$dir/discover.sh" --offline "$base")"
fi

jq <<<"$sources $baseSources" -L "$dir" --null-input --tab '
	include "ci";
	input as $head
	| input as $base
	| ([ $head[].entries[].Directory ] | requested(env.ONLY // "" | name_list)) as $dirs
	# (whatever is selected is built on top of its local parents, which are built too, even if they did not change)
	| ($head | changed($base) | with_entries(select(any(.value.entries[].Directory; IN($dirs[])))) | with_parents($head)) as $built
	| ($head | identities) as $identities
	| {
		strategy: ($built | strategy),
		identities: [ $identities[($built | keys[])] ],
	}
'
