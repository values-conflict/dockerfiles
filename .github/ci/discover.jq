# the pure part of "discover.sh": tags and architectures (see ".lib/tags.jq") become "sources" (see "ci.jq")
#
# tests: jq -L .github/ci -L .lib --run-tests .github/ci/discover.jqtest

include "tags";

# input: {
#   namespace: "tainon",
#   commit: <the commit which is being looked at>,
#   dirs: { <dir>: { versions: <"versions.json">, files: { <Dockerfile>: { sourceId, froms, dockerfile } } } },
#   baseArches: { <image>: [ architecture ] }   (of every image which is not one of ours; without it, everything is amd64 and nothing is looked up)
# }
# output: { <sourceId>: <source> } with one source for every Dockerfile which is built (a track of a directory, see "tags.jq")
def sources:
	. as $in
	| [
		$in.dirs
		| to_entries[]
		| .key as $dir
		| .value as $d
		| { dir: $dir, versions: ($d.versions // {}), files: ($d.files | map_values({ froms, dockerfile })) }
		| library_tracks[]
		| . + { dir: $dir, sourceId: $d.files[.file].sourceId, refs: (.tags | map("\($in.namespace)/\($dir):\(.)")) }
	] as $tracks
	| ($tracks | map(. as $t | $t.refs[] | { key: ., value: $t.sourceId }) | from_entries) as $local
	| (
		[ $tracks[].refs[] ] | group_by(.) | map(select(length > 1) | .[0])
		| if length > 0 then error("tags which more than one image builds: \(join(", "))") else . end
	) as $unused
	# the architectures of an image can depend on the ones of the images it is built on, so those come first
	| (
		if $in.baseArches == null then
			$tracks | map(. + { arches: [ "amd64" ] })
		else
			{ known: $in.baseArches, done: [], pending: $tracks }
			| until(
				.pending | length == 0;
				. as $s
				| ($s.pending | map(select(all(.froms[]; . as $from | $s.known[$from] != null or $local[$from] == null)))) as $ready
				| if $ready == [] then
					error("cannot work out the architectures of \($s.pending | map("\(.dir)/\(.file)") | join(", ")): do they build on each other?")
				else . end
				| ($ready | map(. + { arches: track_arches($s.known) })) as $resolved
				| .done += $resolved
				| .known += ($resolved | map(. as $t | $t.refs[] | { key: ., value: $t.arches }) | from_entries)
				| .pending -= $ready
			)
			| .done
		end
	) as $resolved
	| $resolved
	| map(
		. as $t
		| {
			key: $t.sourceId,
			value: {
				sourceId: $t.sourceId,
				entries: [ { GitCommit: $in.commit, Directory: $t.dir, File: $t.file } + (if $t.builder then { Builder: $t.builder } else {} end) ],
				arches: (
					$t.arches
					| map(
						{
							key: .,
							value: {
								tags: $t.refs,
								froms: $t.froms,
								platformString: bashbrew_platform,
								parents: ($t.froms | map({ key: ., value: { sourceId: $local[.] } }) | from_entries),
							},
						}
					)
					| from_entries
				),
			},
		}
	)
	| from_entries
;
