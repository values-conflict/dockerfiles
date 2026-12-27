#!/usr/bin/env bash
set -Eeuo pipefail

# usage: BASHBREW_NAMESPACE=xxx discover.sh [--offline] [commit]
# prints "sources" (see "ci.jq") for every "*/Dockerfile" in the given commit (and every other Dockerfile which "versions.json" has a track for)
# this is the repository-specific part of the pipeline, and reads only git objects (so any commit can be inspected without checking it out)
# the tags and architectures of every image come from its "versions.json" (see "discover.jq"), and the architectures of the base images from their registries
# "--offline" does not look at any registry, and says everything is amd64: that is all that is needed to tell *what* changed, not what is built

offline=
if [ "${1:-}" = '--offline' ]; then
	offline=1
	shift
fi

dir="$(readlink -ve "$BASH_SOURCE")"
dir="$(dirname "$dir")"

source "$dir/../../.lib/err.sh"

commit="${1:-HEAD}"
: "${BASHBREW_NAMESPACE:?}"

commit="$(git rev-parse --verify "$commit^{commit}")"
files="$(git ls-tree -r --name-only --full-tree "$commit")"
dockerfiles="$(grep -E '^[^/]+/Dockerfile$' <<<"$files" || :)"

# usage: image_froms blob
# external images used by "FROM", "COPY --from", and "RUN --mount=from=" (stage names excluded), one per line
image_froms() {
	gawk '
		function ref(r) {
			if (r == "" || r == "scratch" || r ~ /^[0-9]+$/ || tolower(r) in stages) return
			if (r ~ /[$]/) { print "error: variables in image references are not supported: " r > "/dev/stderr"; exit 1 }
			if (r !~ /@/ && r !~ /:[^\/]*$/) r = r ":latest"
			print r
		}
		toupper($1) == "FROM" {
			for (i = 2; $i ~ /^--/; i++) {}
			ref($i)
			if (toupper($(i + 1)) == "AS") stages[tolower($(i + 2))] = 1
			next
		}
		toupper($1) == "COPY" || toupper($1) == "RUN" {
			for (i = 2; $i ~ /^--/; i++) {
				if (match($i, /^--from=/)) ref(substr($i, RLENGTH + 1))
				else if ($i ~ /^--mount=/ && match($i, /[=,]from=[^,]+/)) ref(substr($i, RSTART + 6, RLENGTH - 6))
			}
		}
	' <<<"$1"
}

# for every directory: its "versions.json" and, for every Dockerfile it builds, a "sourceId" and the images it builds on
dirs='{}'
names=
for dockerfile in $dockerfiles; do
	name="${dockerfile%/*}"
	names+=" $name"

	versions='{}'
	if grep -qFx "$name/versions.json" <<<"$files"; then
		versions="$(git cat-file blob "$commit:$name/versions.json")"
	fi

	# (every track of "versions.json" is built from a Dockerfile of its own, see "tags.jq")
	tracks="$(jq <<<"$versions" --raw-output '(.variants // [ "" ])[] | if . == "" then "Dockerfile" else "Dockerfile.\(.)" end')"

	tree="$(git rev-parse "$commit:$name")"
	dirFiles='{}'
	for file in $tracks; do
		grep -qFx "$name/$file" <<<"$files" || { echo >&2 "error: '$name/versions.json' has a track for '$file', but there is no '$name/$file'!"; exit 1; }

		# (the id of a plain "Dockerfile" has always been this, so it stays this)
		id="$name $tree"
		if [ "$file" != 'Dockerfile' ]; then
			id="$name $file $tree"
		fi
		sourceId="$(sha256sum <<<"$id")"
		sourceId="${sourceId%% *}"

		blob="$(git cat-file blob "$commit:$name/$file")"
		froms="$(image_froms "$blob")" || exit "$?"
		froms="$(jq <<<"$froms" --raw-input --null-input --compact-output '[ inputs | select(. != "") ] | unique')"

		dirFiles="$(jq <<<"$dirFiles" --compact-output --arg file "$file" --arg sourceId "$sourceId" --argjson froms "$froms" --arg dockerfile "$blob" '.[$file] = { $sourceId, $froms, $dockerfile }')"
	done

	dirs="$(jq <<<"$dirs" --compact-output --arg name "$name" --argjson versions "$versions" --argjson files "$dirFiles" '.[$name] = { $versions, $files }')"
done

# the images which are not ours (an image of ours is "$BASHBREW_NAMESPACE/<directory>:<tag>")
input="$(
	jq <<<"$dirs" --compact-output --arg namespace "$BASHBREW_NAMESPACE" --arg commit "$commit" '
		{ $namespace, $commit, dirs: . }
	'
)"
if [ -z "$offline" ]; then
	external="$(
		jq <<<"$input" --raw-output '
			.namespace as $ns
			| (.dirs | keys) as $names
			| [
				.dirs[].files[].froms[]
				| select(. as $from | any($names[]; . as $n | $from | startswith("\($ns)/\($n):")) | not)
			]
			| unique[]
		'
	)"
	baseArches='{}'
	if [ -n "$external" ]; then
		# (word splitting is on purpose: an image reference has no spaces)
		baseArches="$("$dir/base-arches.sh" $external)"
	fi
	input="$(jq <<<"$input" --compact-output --argjson baseArches "$baseArches" '. + { $baseArches }')"
fi

# everything is collected before anything is printed, so a failure above can never leave a partial result behind
jq <<<"$input" -L "$dir" -L "$dir/../../.lib" --tab 'include "discover"; sources'
