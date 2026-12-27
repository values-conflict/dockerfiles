#!/usr/bin/env bash
set -Eeuo pipefail

# usage: BASHBREW_NAMESPACE=xxx land.sh <directory>
# applies every tested update found in <directory> ("name.patch" plus "name.tested.json") on top of HEAD
# an update is only kept if what HEAD would now build is exactly what was tested, so anything else waits for the next run

dir="$(readlink -ve "$BASH_SOURCE")"
dir="$(dirname "$dir")"

source "$dir/../../.lib/err.sh"

updates="$1"; shift
[ -d "$updates" ] || exit 0 # no artifacts at all

patches="$(find "$updates" -type f -name '*.patch' | sort)"

for patch in $patches; do
	name="$(basename "$patch" .patch)"
	tested="${patch%.patch}.tested.json"
	before="$(git rev-parse HEAD)"

	if ! git am --3way "$patch"; then
		git am --abort
		echo >&2 "skipping $name: does not apply"
		continue
	fi

	# the jobs which produced these run freshly downloaded software, so an update may only touch its own directory
	if ! git diff --quiet "$before" HEAD -- . ":(exclude,literal)$name"; then
		git reset --hard "$before"
		echo >&2 "error: update for '$name' modifies files outside '$name/'"
		exit 1
	fi

	# (only identities are compared here, so no registry is asked)
	sources="$("$dir/discover.sh" --offline HEAD)"
	current="$(jq <<<"$sources" -L "$dir" --slurpfile tested "$tested" 'include "ci"; . as $now | $tested[0] | all_current($now)')"
	if [ "$current" != 'true' ]; then
		git reset --hard "$before"
		echo >&2 "skipping $name: something it builds on changed since it was tested"
	fi
done
