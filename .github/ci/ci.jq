# the shared decisions of the CI pipeline (tests: jq -L .github/ci --run-tests .github/ci/ci.jqtest)
#
# "sources" here is the subset of https://github.com/docker-library/meta-scripts "sources.json" that we use:
#   { <sourceId>: { sourceId, entries: [ { Directory, File } ], arches: { <arch>: { tags, froms, parents: { <ref>: { sourceId } } } } } }

# input: sources
# output: { <sourceId>: <identity string> }, where an identity covers a source *and* everything it is built from locally
# (a "sourceId" only describes the source itself, so it does not change when a parent does)
def identities:
	. as $sources
	| def identity($id):
		[ $id, ([ $sources[$id].arches[].parents[]?.sourceId // empty ] | unique | map(identity(.))) ]
	;
	with_entries(.value = (identity(.key) | tojson))
;

# input: sources
# output: the subset which does not exist in $base (new, modified, or built on something which is)
def changed($base):
	[ $base | identities[] ] as $old
	| identities as $new
	| with_entries(select(IN($new[.key]; $old[]) | not))
;

# input: list of identity strings which were built and tested
# output: whether every one of them is exactly what $now would build
def all_current($now):
	. - [ $now | identities[] ]
	| length == 0
;

# input: string of space or comma separated names
# output: array of those names
def name_list:
	[ splits("[[:space:],]+") | select(. != "") ]
;

# input: one source
# output: the sourceIds of the local images it is built on directly
def parent_ids:
	[ .arches[].parents[]?.sourceId // empty ] | unique
;

# output: $id, followed by everything it is (transitively) built on locally
def lineage($sources; $id):
	$id, ($sources[$id] // error("source \($id) is missing (a local parent has to be planned along with its children)") | parent_ids[] as $parent | lineage($sources; $parent))
;

# input: sources (usually the output of "changed")
# output: those, plus everything they are built on locally (even if it did not change), taken from $all
# (a child must always be built on top of the parent we built ourselves, never one pulled from a registry)
def with_parents($all):
	[ keys[] | lineage($all; .) ] | unique | map({ key: ., value: $all[.] }) | from_entries
;

# input: sources (closed over their local parents)
# output: arrays of sourceIds: every image which shares a local parent or child is in the same group, in build order (parents first)
def groups:
	. as $sources
	| def depth($id): [ $sources[$id] | parent_ids[] | depth(.) ] | ((max // -1) + 1);
	reduce (keys[] | [ lineage($sources; .) ] | unique) as $set ([];
		. as $groups
		| ($groups | map(select(any(.[]; IN($set[]))))) as $hit
		| ($groups - $hit) + [ (($hit | add) // []) + $set | unique ]
	)
	| map(sort_by(depth(.)))
	| sort
;

# input: array of the directories which exist
# output: the ones asked for (all of them, if none were), failing on any which do not exist
def requested($names):
	($names - .) as $unknown
	| if $unknown != [] then
		error("no such image(s): \($unknown | join(", "))")
	elif $names == [] then
		.
	else
		map(select(IN($names[])))
	end
;

# the runner for every architecture we can test: an image is built and tested on each of the ones it has, and only those
# TODO decide what to do when there are too many jobs: GitHub allows 256 in a matrix, and a job's output (which is how the strategy gets to the jobs) can be 1 MB at most, and there is one job per group of images per architecture here (and more in a repository with more images)
# (some of the ideas: one matrix per architecture, or several matrices which split the groups between them, or fewer and longer jobs by merging more groups into one)
def runners: {
	"amd64": "ubuntu-latest",
	"arm64v8": "ubuntu-26.04-arm",
};

# the syntax every BuildKit build is told to use, whatever the "syntax" directive of its Dockerfile says (like bashbrew and its meta-scripts, which do this too)
def buildkit_syntax: "tianon/buildkit";

# input: one source
# output: one GHA "matrix.include" item (for the architecture $arch), in the same shape as bashbrew's "scripts/github-actions/generate.sh"
def job($arch):
	.entries[0] as $entry
	| (.arches[$arch] // error("\(.entries[0].Directory)/\(.entries[0].File) has no \($arch)")) as $a
	| $a.tags[0] as $tag
	| {
		# (the name of an amd64 job is what it has always been)
		name: ($tag + if $arch == "amd64" then "" else " (\($arch))" end),
		os: runners[$arch],
		runs: {
			prepare: "[ -d ~/oi ] || git clone --depth 1 https://github.com/docker-library/official-images.git -b master ~/oi",
			# (local parents are never pulled, they are built by the same job right before whatever uses them)
			pull: (
				$a.froms
				| map(select(. != "scratch" and $a.parents[.].sourceId == null) | "docker pull " + @sh)
				| join("\n")
			),
			build: (
				[
					"docker buildx build --progress=plain",
					@sh "--platform \($a.platformString)",
					(if $entry.Builder == "buildkit" then @sh "--build-arg BUILDKIT_SYNTAX=\(buildkit_syntax)" else empty end),
					($a.tags[] | "--tag " + @sh),
					@sh "--file \($entry.Directory + "/" + $entry.File)",
					($entry.Directory | @sh),
					empty
				]
				| join(" ")
			),
			history: @sh "docker history \($tag)",
			test: (
				[
					@sh "set -- \($tag)",
					"if [ -s ./.test/config.sh ]; then set -- --config ~/oi/test/config.sh --config ./.test/config.sh \"$@\"; fi",
					"~/oi/test/run.sh \"$@\""
				]
				| join("\n")
			),
			images: @sh "docker image ls \($tag)",
		},
	}
;

# input: jobs, in build order
# output: one job which runs all of them, one step at a time (so every build is done before any test, and parents come first)
def merge_jobs:
	. as $jobs
	| {
		name: (map(.name) | join(", ")),
		os: .[0].os,
		runs: (
			[ "prepare", "pull", "build", "history", "test", "images" ]
			| map(
				. as $step
				| {
					key: $step,
					# (preparing is idempotent, so once is enough)
					value: (if $step == "prepare" then $jobs[0].runs[$step] else ($jobs | map(.runs[$step] | select(. != "")) | join("\n")) end),
				}
			)
			| from_entries
		),
	}
;

# input: sources (closed over their local parents, see "with_parents")
# output: GHA "strategy", with one job per group of images which build on each other, for every architecture they have (and we can test)
def strategy:
	. as $sources
	# (a source we have no runner for at all is a mistake to notice, not a gap to leave quietly)
	| [ $sources[] | select((.arches | keys | map(in(runners)) | any) | not) | "\(.entries[0].Directory)/\(.entries[0].File)" ] as $untestable
	| if $untestable != [] then
		error("no runner for any architecture of \($untestable | join(", ")): \(runners | keys | join(", ")) are what there are")
	else . end
	| {
		"fail-fast": false,
		matrix: {
			include: [
				runners
				| keys[]
				| . as $arch
				# (a child never has an architecture its parent does not, so what is left of the sources is still closed over its parents)
				| ($sources | map_values(select(.arches | has($arch)))) as $mine
				| $mine
				| groups[]
				| map($mine[.] | job($arch))
				| merge_jobs
			],
		},
	}
;
