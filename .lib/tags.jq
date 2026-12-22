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

# input: { dir, versions, files: { <file>: { froms, commit } }, baseArches: { <image>: [ arch ] }, builder? }
#   versions: the content of "versions.json"
#   files: for every Dockerfile, the (external) images it builds on and the commit it was last changed in
#   baseArches: the architectures of every one of those images
# output: array of library entries, as { Tags, Architectures, GitCommit, Directory, File, Builder? }
def library_entries:
	. as $in
	| [
		.versions
		| tracks[]
		| . as $track
		| (if .name == "" then "Dockerfile" else "Dockerfile.\(.name)" end) as $file
		| ($in.files[$file] // error("no \($file) for track \(.name | tojson)")) as $f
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
			commit: $f.commit,
			archSets: $track.archSets,
			archNot: $track.archNot,
			froms: $f.froms,
		}
	]
	| claim_tags
	| map(
		# (only for the tracks which are left: one which was dropped never needs its architectures to make sense)
		.file as $file
		| .archNot as $not
		| {
			Tags: (.tags + (.pinned // []) | dedupe),
			# no "arches" anywhere means whatever the base images support, { "amd64": {} } is how to say "only that", and { "s390x": false } is "anything but that"
			Architectures: (
				[
					.archSets[],
					(.froms[] | $in.baseArches[.] // error("unknown architectures for \(.)"))
				]
				| intersection
				| . - $not
				| sort
				| if length == 0 then error("no architectures in common for \($file)") else . end
			),
			GitCommit: .commit,
			Directory: $in.dir,
			File: .file,
			Builder: $in.builder,
		}
		| with_entries(select(.value != null))
	)
;

# input: library entries
# output: bashbrew library text (a header, then one block per entry)
def library_text($maintainers; $gitRepo):
	([ "Maintainers: \($maintainers)", "GitRepo: \($gitRepo)" ] | join("\n")) as $header
	| [
		$header,
		(
			.[]
			| [
				"Tags: \(.Tags | join(", "))",
				"Architectures: \(.Architectures | join(", "))",
				"GitCommit: \(.GitCommit)",
				if .Directory != "." then "Directory: \(.Directory)" else empty end,
				if .File != "Dockerfile" then "File: \(.File)" else empty end,
				if .Builder then "Builder: \(.Builder)" else empty end
			]
			| join("\n")
		)
	]
	| join("\n\n") + "\n"
;
