#!/usr/bin/env bash
set -Eeuo pipefail

# without this, "set -e" is switched off inside "$(...)", so "x="$(failing | thing)"" inside a function called that way would carry on
shopt -s inherit_errexit

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/fetch.sh"
source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/github.sh"

# usage:
#   candidates="$(git_tag_candidates "$tags" series=0.13)"   # newest first, see "git.sh"
#   hook_something() { ...; }                                   # reads "$tag" "$version" "$commit", returns non-zero to reject
#   picked="$(versions_pick 'label' hook_something hook_other <<<"$candidates")"
#
# the candidates are tried newest first, and the first one every hook accepts is printed (as JSON, with anything the hooks added)
# a hook runs in the calling shell, so it sees the caller's variables as well as "tag", "version" and "commit" (the candidate being tried), and it can:
#   - set "extra" to a JSON object to merge into the result (start of every hook run: empty)
#   - return non-zero to reject the candidate (say why on stderr)
#   - exit to abort everything (for something that is not a property of the candidate, like the network being down)
# (hooks run inside an "if", so "set -e" does nothing in them: use explicit "|| return" )
versions_pick() {
	local label="$1"; shift

	local candidates
	candidates="$(cat)"

	# (a separate step, so that a failure here stops us instead of looking like "no candidates": a process substitution would swallow it)
	local rows
	rows="$(jq <<<"$candidates" -r '.[] | [ .tag, .version, .commit ] | @tsv')" || return "$?"

	local tag version commit hook extra rejected index=0
	local -a extras
	while IFS=$'\t' read -r -u 3 tag version commit; do
		rejected=
		extras=()
		for hook; do
			extra=
			if ! "$hook"; then
				echo >&2 "$label: skipping $version (${hook#hook_})"
				rejected=1
				break
			fi
			if [ -n "$extra" ]; then
				extras+=( "$extra" )
			fi
		done
		if [ -z "$rejected" ]; then
			echo >&2 "$label: $version"
			# (command substitutions do not stop on failure by themselves in bash, hence the explicit "|| return")
			local merged
			merged="$(printf '%s\n' "${extras[@]:-null}" | jq --slurp --compact-output 'map(select(. != null)) | add // {}')" || return "$?"
			jq <<<"$candidates" -c --argjson index "$index" --argjson extras "$merged" '.[$index] + $extras' || return "$?"
			return 0
		fi
		index="$(( index + 1 ))"
	done 3<<<"$rows"

	echo >&2 "$label: no candidate accepted!"
	return 1
}


# the helpers below are for hooks that need something from a GitHub release: they read "$repo" (a "https://github.com/foo/bar" URL) and "$tag" (the candidate being tried)
# a missing asset is a 404, which "fetch_optional" says with the exit status 44, and makes the hook reject the candidate when written as "release_text ... || return 1"
# anything else (like the network being down, after its retries) stops everything instead of quietly falling back to an older version, and "fetch" has said what it was

_release_status() {
	local rc="$1" asset="$2"
	case "$rc" in
		0) ;;
		44) echo >&2 "$repo: $tag has no published '$asset'"; return 1 ;;
		*) exit "$rc" ;;
	esac
}

# usage: release_text 'SHA256SUMS' sums || return 1
# puts the content of a (text) release asset in the variable named by the second argument
release_text() {
	local asset="$1" rc=0 body
	body="$(fetch_optional "$repo/releases/download/$tag/$asset")" || rc="$?"
	_release_status "$rc" "$asset" || return 1
	printf -v "$2" '%s' "$body"
}

# usage: release_api release || return 1
# puts the GitHub API's JSON for the release of "$tag" (see "github_api") in the variable named by the first argument
# (for the "digest" GitHub records for every asset, when upstream publishes no checksums of its own)
release_api() {
	github_api "repos/${repo#https://github.com/}/releases/tags/$tag" "$1"
}

# usage:
#   repo='https://github.com/foo/bar'; asset='SHA256SUMS'
#   versions_pick 'bar' hook_release-asset <<<"$candidates"
# rejects a tag whose release does not have "$asset" (yet), and leaves the asset's content in "asset_body"
hook_release-asset() {
	release_text "$asset" asset_body
}
