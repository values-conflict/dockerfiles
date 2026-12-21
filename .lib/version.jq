# a sort key for version strings: "sort_by(version_key)" orders oldest to newest, and keys compare with plain "<" and ">"
# "1.2.3rc4" < "1.2.3" < "1.2.3-p1", "rc2" < "rc10", and a leading "v" is ignored
#
# the shape is [ [ release numbers ], [ marker, suffix tokens... ] ] where the marker is 0 for a pre-release, 1 for a final release, and 2 for anything else (post-releases, "-p1", "+build", ...)
# the suffix is the only part that goes through "scan", so a plain "X.Y.Z" never pays for it
def version_key:
	ltrimstr("v")
	| capture("^(?<release>[0-9]+(?:[.][0-9]+)*)(?<rest>.*)$") // error("unparseable version: \(.)")
	| [
		(
			.release
			| split(".")
			| map(tonumber)
			# TODO unsure whether this is right: it makes "1.2" and "1.2.0" the same version (which is usually what upstreams mean), but an upstream where "1.2" and "1.2.0" are different releases would compare wrongly
			| until(length < 2 or .[-1] != 0; .[:-1])
		),
		(
			.rest
			| ltrimstr("-") | ltrimstr(".") | ltrimstr("~")
			| if . == "" then
				[1]
			elif test("^(?:a|b|c|alpha|beta|rc|pre|preview|dev|m|milestone)(?:[^a-z]|$)"; "i") then
				[ 0, (scan("[0-9]+|[a-zA-Z]+") | tonumber? // ascii_downcase) ]
			else
				[ 2, (scan("[0-9]+|[a-zA-Z]+") | tonumber? // .) ]
			end
		)
	]
;

# true if the version is a pre-release ("1.2.3-rc1", "1.2.3~beta"), false otherwise
def version_is_prerelease:
	version_key[1][0] == 0
;

# given the output of "git ls-remote --tags" (a string), returns every tag that looks like a version as { tag, version, commit }, newest first
# (annotated tags are listed twice, and the "^{}" line is the commit the tag points to, so that one wins)
def git_tag_versions:
	[
		split("\n")[]
		| capture("^(?<commit>[0-9a-f]+)\trefs/tags/(?<tag>.+?)(?<peeled>\\^\\{\\})?$")?
		# (only "1.2.3" and "v1.2.3" style tags: not "vscode-v1.2.3" or "b1234")
		| select(.tag | test("^v?[0-9]+(?:[.][0-9]+)*(?:[-.~+]|$|[0-9a-zA-Z])") and (try (version_key | true) catch false))
	]
	| reduce .[] as $t ({}; .[$t.tag] = if $t.peeled != "" then $t else (.[$t.tag] // $t) end)
	| [ .[] | { tag, version: (.tag | ltrimstr("v")), commit } ]
	| sort_by(.version | version_key)
	| reverse
;

# given a list from git_tag_versions, keeps the candidates for one track
#   $series: "" for any, or "0.13" for 0.13, 0.13.1, 0.13.0-rc1, ... (not 0.130)
#   $prereleases: "no" (the default for an empty string), "yes", or "only"
#   $pin: "" for any, or one exact version
def select_track($series; $prereleases; $pin):
	map(select(
		($pin == "" or .version == $pin)
		and ($series == "" or (.version | ltrimstr($series) | . == "" or test("^[-.~]") and (. != $series)))
		and (
			($prereleases == "yes")
			or (($prereleases == "only") == (.version | version_is_prerelease))
		)
	))
;

# given two lists of components (the output of ".github/ci/version-components.jq": "1.2.3" or "name 1.2.3" strings), returns a description of each one whose version went backwards
# a component that is new, or whose version is not comparable (a commit, a date), is never a downgrade
def version_downgrades($before; $after):
	def parts: capture("^(?:(?<key>.*) )?(?<version>[^ ]+)$") | .key //= "";
	($before | map(parts | { (.key): .version }) | add // {}) as $old
	| [
		$after[]
		| parts
		| . as $new
		| select(
			$old[$new.key] != null
			and (try (($new.version | version_key) < ($old[$new.key] | version_key)) catch false)
		)
		| "\(if .key != "" then .key + " " else "" end)\($old[.key]) -> \(.version)"
	]
;
