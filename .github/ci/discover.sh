#!/usr/bin/env bash
set -Eeuo pipefail

# usage: BASHBREW_NAMESPACE=xxx discover.sh [commit]
# prints "sources" (see "ci.jq") for every "*/Dockerfile" in the given commit
# this is the repository-specific part of the pipeline, and reads only git objects (so any commit can be inspected without checking it out)

commit="${1:-HEAD}"
: "${BASHBREW_NAMESPACE:?}"

commit="$(git rev-parse --verify "$commit^{commit}")"
files="$(git ls-tree -r --name-only --full-tree "$commit")"
dockerfiles="$(grep -E '^[^/]+/Dockerfile$' <<<"$files" || :)"

units=
for dockerfile in $dockerfiles; do
	dir="${dockerfile%/*}"

	tree="$(git rev-parse "$commit:$dir")"
	sourceId="$(sha256sum <<<"$dir $tree")"
	sourceId="${sourceId%% *}"

	# external images used by "FROM", "COPY --from", and "RUN --mount=from=" (stage names excluded)
	froms="$(
		git cat-file blob "$commit:$dockerfile" | gawk '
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
		'
	)"

	unit="$(
		jq <<<"$froms" --raw-input --null-input --compact-output \
			--arg sourceId "$sourceId" \
			--arg commit "$commit" \
			--arg dir "$dir" \
			--arg tag "$BASHBREW_NAMESPACE/$dir:latest" \
			'
				{
					$sourceId,
					entries: [ { GitCommit: $commit, Directory: $dir, File: "Dockerfile", Builder: "buildkit" } ],
					arches: {
						amd64: {
							tags: [ $tag ],
							froms: ([ inputs | select(. != "") ] | unique),
							platformString: "linux/amd64",
						},
					},
				}
			'
	)"
	units+="$unit"$'\n'
done

# everything is collected before anything is printed, so a failure above can never leave a partial result behind
jq <<<"$units" --null-input --tab '
	[ inputs ]
	# a reference to one of our own tags is a local parent
	| (map({ key: .arches.amd64.tags[], value: .sourceId }) | from_entries) as $local
	| map(
		.arches.amd64 |= (.parents = (.froms | map({ key: ., value: { sourceId: $local[.] } }) | from_entries))
		| { key: .sourceId, value: . }
	)
	| from_entries
'
