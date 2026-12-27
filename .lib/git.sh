#!/usr/bin/env bash
set -Eeuo pipefail

_libDir="$(dirname "$(readlink -ve "$BASH_SOURCE")")"
source "$_libDir/hooks.sh"

# usage: tags="$(git_tag_versions 'https://github.com/foo/bar.git')"
# one "git ls-remote" and one "jq", whatever number of tracks are then picked from the result (see "git_tag_candidates")
git_tag_versions() {
	local repo="$1"; shift
	# (not a pipe, so that a failing "git ls-remote" never feeds an empty list to "jq")
	local lines
	lines="$(retry git ls-remote --tags "$repo")" || return "$?"
	jq <<<"$lines" -L "$_libDir" --raw-input --slurp --compact-output 'include "version"; git_tag_versions'
}

# usage: git_tag_candidates "$tags" [series=0.13] [prereleases=no|yes|only] [pin=1.2.3]
# prints the candidates for one track, newest first, from the output of "git_tag_versions"
git_tag_candidates() {
	local tags="$1"; shift
	local series= prereleases=no pin=
	local arg
	for arg; do
		case "$arg" in
			series=* | prereleases=* | pin=*) local "$arg" ;;
			*) echo >&2 "error: unknown track option: '$arg'"; return 1 ;;
		esac
	done
	jq <<<"$tags" -L "$_libDir" -c --arg series "$series" --arg prereleases "$prereleases" --arg pin "$pin" \
		'include "version"; select_track($series; $prereleases; $pin)'
}
