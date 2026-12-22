# tags, architectures, and bashbrew library entries for an image directory, all derived from its "versions.json"
#
# a directory is one or more "tracks", named by the "variants" list in its "versions.json" ("" is the top level; no list means just the top level)
# every track has a "version" and builds from "Dockerfile" (top level) or "Dockerfile.<name>" (everything else)
# architectures are bashbrew architectures: every "arches" object found anywhere in the track (and in the top level, which every track shares) is intersected with the architectures of every base image of its Dockerfile
# no "arches" at all is every architecture the base images have, { "amd64": {} } is how to say "only that", and { "s390x": false } is how to say "all of them but that" (an exclusion wins over everything, and can be shared by all tracks like the rest)
# (the top level is both the default track's own data and what the other tracks share, so a track whose architectures do not overlap with the top level's has none: that is an error, not a guess)
#
# tags come from the version ("1.2.3" is 1.2.3, 1.2, 1), plus "latest" for the top level and the name of every other track
# a track can say more in a "tags" object of its own (the top level's one is the default track's, unlike "arches" it is not shared):
#   only: [ ... ]      exactly these tags
#   add: [ ... ]       these, on top of the derived ones (no other track can take them away)
#   remove: [ ... ]    take these derived ones away
#   aliases: false     only the full version, for versions which are not dotted releases
#   suffix: "alpine"   a flavor: every tag gets "-alpine" and "latest" becomes "alpine" (a flavor is its own group when deciding that a pre-release is obsolete)
#
# tests: jq -L .lib --run-tests .lib/tags.jqtest

include "version";

# a version made safe to be (part of) a tag
def tag_safe:
	gsub("~"; "-") | gsub("[+]"; "_")
;

# input: a version
# output: the tags for it, most specific first ("1.2.3" is 1.2.3, 1.2, and 1; a pre-release is only itself)
def version_aliases:
	ltrimstr("v") as $version
	| if $version | version_is_prerelease then
		[ $version ]
	else
		[ $version | recurse(if test("[.+~-]") then sub("[.+~-][^.+~-]*$"; "") else empty end) ]
	end
	| map(tag_safe)
;

# input: array
# output: the same without repeats, in the order they first appear
def dedupe:
	reduce .[] as $item ([]; if any(.[]; . == $item) then . else . + [$item] end)
;

# input: array of { name, version, tags, pinned?, group? } (the tags a track would like, most specific first, and the ones it insists on)
# output: the same, minus
#   - pre-releases which are not newer than the best release of their group (once there is a 1.2.0, "1.2.0-rc2" is not interesting any more; a flavor like "alpine" is a group of its own)
#   - every tag a track does not deserve: each tag goes to the track with the highest version that wants it (the earlier track, for a tie), and "pinned" ones are never taken away
#   - tracks that have nothing left
def claim_tags:
	. as $all
	| (
		[ $all[] | select(.version != null and (.version | version_is_prerelease | not)) | { group: (.group // ""), key: (.version | version_key) } ]
		| group_by(.group)
		| map({ key: .[0].group, value: (map(.key) | max) })
		| from_entries
	) as $best
	| [
		$all[]
		| select(
			.version == null
			or (.version | version_is_prerelease | not)
			or $best[.group // ""] == null
			or (.version | version_key) > $best[.group // ""]
		)
	] as $tracks
	| ($tracks | map(if .version == null then [[-1], [0]] else .version | version_key end)) as $keys
	| $tracks
	| to_entries
	| map(
		.key as $i
		| .value
		| .tags |= map(
			select(
				. as $tag
				| [
					range(0; $tracks | length)
					| select(
						. != $i
						and any($tracks[.].tags[]; . == $tag)
						and ($keys[.] > $keys[$i] or ($keys[.] == $keys[$i] and . < $i))
					)
				]
				| length == 0
			)
		)
		| select((.tags + (.pinned // [])) | length > 0)
	)
;

# input: array of arrays
# output: what they all have in common, in the order of the first one
def intersection:
	if length == 0 then [] else reduce .[1:][] as $set (.[0]; . - (. - $set)) end
;

# input: any JSON
# output: the architectures named by every "arches" object anywhere in it, one array per object (an architecture whose value is false is not named: it is excluded, see "arch_exclusions")
def arch_sets:
	[ .. | objects | .arches? | objects | with_entries(select(.value != false)) | select(length > 0) | keys ]
;

# input: any JSON
# output: the architectures any "arches" object anywhere in it excludes, with { "s390x": false }
def arch_exclusions:
	[ .. | objects | .arches? | objects | to_entries[] | select(.value == false) | .key ] | unique
;

# input: "versions.json"
# output: its tracks, as { name, version, tagOpts, archSets, archNot }
def tracks:
	. as $v
	| ($v.variants // [ "" ]) as $names
	| ($v | delpaths([ $names[] | select(. != "") | [ . ] ]) | del(.variants)) as $top
	| [
		$names[]
		| . as $name
		| if $name == "" then
			{ name: $name, version: $top.version, tagOpts: ($top.tags // {}), archSets: ($top | arch_sets), archNot: ($top | arch_exclusions) }
		else
			{ name: $name, version: $v[$name].version, tagOpts: ($v[$name].tags // {}), archSets: (($top | arch_sets) + ($v[$name] | arch_sets)), archNot: ((($top | arch_exclusions) + ($v[$name] | arch_exclusions)) | unique) }
		end
	]
;

# input: the text of a Dockerfile
# output: whether it needs BuildKit (the builder of bashbrew is classic unless it says otherwise): a feature which only BuildKit has, in an instruction (the options come first)
# (a "syntax" directive is not one: it is ignored, because every build is told which syntax to use, see "BUILDKIT_SYNTAX" in "ci.jq")
def needs_buildkit:
	split("\n")
	| any(
		.[];
		test("^\\s*#\\s*check\\s*="; "i")
		or test("^\\s*RUN\\s+(?:--\\S+\\s+)*?--(?:mount|network|security)(?:=|\\s|$)"; "i")
		or test("^\\s*(?:COPY|ADD)\\s+(?:--\\S+\\s+)*?--(?:link|chmod|parents|exclude|checksum|keep-git-dir|unpack)(?:=|\\s|$)"; "i")
		# (the platform arguments of a build are only there with BuildKit)
		or (test("^\\s*#") | not) and test("[$][{]?(?:TARGET|BUILD)(?:PLATFORM|OS|ARCH|VARIANT)\\b")
	)
;

# input: the text of a Dockerfile
# output: whether it has a heredoc ("RUN <<EOF"), which is not supported (and not the "<<<" of a shell)
def has_heredoc:
	split("\n")
	| any(.[]; test("^\\s*(?:RUN|COPY|ADD)\\b.*(?<!<)<<-?\\s*[\"']?[A-Za-z_]"; "i"))
;

# input: { dir, versions, files: { <file>: { froms, dockerfile? } } }
#   versions: the content of "versions.json"
#   files: for every Dockerfile, the images it builds on and (to tell if it needs BuildKit) its text
# output: the tracks of the directory (the ones which are left once tags are claimed), as { name, version, tags, file, froms, builder, archSets, archNot }
# (architectures are a separate step, see "track_arches", because those of an image can depend on the ones of another image of the same repository)
def library_tracks:
	. as $in
	| [
		.versions
		| tracks[]
		| . as $track
		| (if .name == "" then "Dockerfile" else "Dockerfile.\(.name)" end) as $file
		| ($in.files[$file] // error("no \($file) for track \(.name | tojson)")) as $f
		| if ($f.dockerfile // "" | has_heredoc) then error("\($file) has a heredoc, which is not supported") else . end
		| .tagOpts as $opts
		| ($opts.suffix // "") as $suffix
		| (.name | tag_safe) as $name
		| (
			.version
			| if . == null then
				[]
			elif $opts.aliases == false then
				[ ltrimstr("v") | tag_safe ]
			else version_aliases end
			| map(if $suffix == "" then . else . + "-" + $suffix end)
		) as $aliases
		| (
			$aliases
			+ if $name == "" then
				# ("latest" of a flavor is the flavor)
				[ if $suffix == "" then "latest" else $suffix end ]
			elif any($aliases[]; . == $name) then
				[]
			else [ $name ] end
			| map(select(. as $tag | any(($opts.remove // [])[]; . == $tag) | not))
		) as $derived
		| {
			name,
			version,
			group: $suffix,
			# ("only" is every tag there is, "add" comes on top of the derived ones, and neither is ever taken away by another track)
			tags: (if $opts.only then [] else $derived end),
			pinned: ($opts.only // $opts.add // []),
			file: $file,
			archSets: $track.archSets,
			archNot: $track.archNot,
			froms: $f.froms,
			builder: (if ($f.dockerfile // "" | needs_buildkit) then "buildkit" else null end),
		}
	]
	| claim_tags
	| map(. + { tags: (.tags + (.pinned // []) | dedupe) } | del(.pinned, .group))
;

# input: a track (see "library_tracks")
# output: its architectures: every "arches" it names, intersected with the ones of every image it builds on ($base: { <image>: [ arch ] })
# no "arches" anywhere means whatever the base images support, { "amd64": {} } is how to say "only that", and { "s390x": false } is "anything but that"
def track_arches($base):
	. as $track
	| [
		$track.archSets[],
		($track.froms[] | $base[.] // error("unknown architectures for \(.)"))
	]
	| intersection
	| . - $track.archNot
	| sort
	| if length == 0 then error("no architectures in common for \($track.file)") else . end
;

# input: { dir, commit, versions, files: { <file>: { froms, dockerfile? } }, baseArches: { <image>: [ arch ] } }
#   commit: the commit the entries are about (what is built is decided by the tree of a directory, not by this, so one commit is enough for all of them)
#   (see "library_tracks"; baseArches has the architectures of every image in a "froms")
# output: array of library entries, as { Tags, Architectures, GitCommit, Directory, File, Builder? } (the builder is only there when the Dockerfile needs BuildKit)
def library_entries:
	. as $in
	| library_tracks
	| map(
		{
			Tags: .tags,
			Architectures: track_arches($in.baseArches),
			GitCommit: $in.commit,
			Directory: $in.dir,
			File: .file,
			Builder: .builder,
		}
		| with_entries(select(.value != null))
	)
;

# input: a bashbrew architecture
# output: its platform, as docker and OCI spell it
def bashbrew_platform:
	{
		"amd64": "linux/amd64",
		"arm32v5": "linux/arm/v5",
		"arm32v6": "linux/arm/v6",
		"arm32v7": "linux/arm/v7",
		"arm64v8": "linux/arm64/v8",
		"i386": "linux/386",
		"mips64le": "linux/mips64le",
		"ppc64le": "linux/ppc64le",
		"riscv64": "linux/riscv64",
		"s390x": "linux/s390x",
		"windows-amd64": "windows/amd64",
	}[.] // error("unknown architecture: \(.)")
;

# input: a platform of an image index, as { os, architecture, variant? }
# output: its bashbrew architecture (null for anything we do not know, like the "unknown/unknown" of an attestation)
def platform_arch:
	"\(.os)/\(.architecture)" + (if .variant then "/\(.variant)" else "" end)
	| {
		"linux/amd64": "amd64",
		"linux/arm/v5": "arm32v5",
		"linux/arm/v6": "arm32v6",
		"linux/arm/v7": "arm32v7",
		"linux/arm": "arm32v7",
		"linux/arm64": "arm64v8",
		"linux/arm64/v8": "arm64v8",
		"linux/386": "i386",
		"linux/mips64le": "mips64le",
		"linux/ppc64le": "ppc64le",
		"linux/riscv64": "riscv64",
		"linux/s390x": "s390x",
		"windows/amd64": "windows-amd64",
	}[.]
;

# input: array of objects
# output: the value of $field which the most of them have (the first one to be seen, for a tie), or null if there are none or any of them has none
def common($field):
	map(.[$field]) as $values
	| if any($values[]; . == null) then
		null
	else
		reduce $values[] as $v (
			[];
			if any(.[]; .value == $v) then
				map(if .value == $v then .count += 1 else . end)
			else . + [ { value: $v, count: 1 } ] end
		)
		| sort_by(-.count)
		| .[0].value // null
	end
;

# input: library entries
# output: bashbrew library text: a global paragraph (with the maintainers, the repository, and the ref it is fetched with), then one paragraph for every entry
# what the entries have in common goes in the global paragraph (the value most of them have, for each field), and an entry only says it again when it is different
# ($gitFetch is the ref which has the commit, like "refs/heads/main": it has to be there unless that is bashbrew's "refs/heads/master", since the commit is looked for in it and nowhere else)
def library_text($maintainers; $gitRepo; $gitFetch):
	(if $gitFetch == null or ($gitFetch | test("^refs/(?:heads|tags)/[^*?:]+$")) then . else error("GitFetch has to be a ref like refs/heads/main, not \($gitFetch)") end)
	| . as $entries
	| [ "GitCommit", "Directory", "File", "Architectures", "Builder" ] as $fields
	# (what bashbrew assumes when a field is not there at all)
	| { Directory: ".", File: "Dockerfile" } as $defaults
	| ($fields | map(. as $field | { key: $field, value: ($entries | common($field)) }) | from_entries) as $global
	| def line($field; $value):
		if $value | type == "array" then
			"\($field): \($value | join(", "))"
		else "\($field): \($value)" end
	;
	[
		(
			[
				"Maintainers: \($maintainers)",
				"GitRepo: \($gitRepo)",
				(if $gitFetch != null and $gitFetch != "refs/heads/master" then "GitFetch: \($gitFetch)" else empty end),
				(
					$fields[]
					| . as $field
					| $global[$field] as $value
					| select($value != null and $value != $defaults[$field])
					| line($field; $value)
				)
			]
			| join("\n")
		),
		(
			$entries[]
			| . as $entry
			| [
				"Tags: \(.Tags | join(", "))",
				(
					$fields[]
					| . as $field
					| $entry[$field] as $value
					| select($value != null and $value != ($global[$field] // $defaults[$field]))
					| line($field; $value)
				)
			]
			| join("\n")
		)
	]
	| join("\n\n") + "\n"
;

# (without a ref, it is the one bashbrew assumes)
def library_text($maintainers; $gitRepo): library_text($maintainers; $gitRepo; null);
