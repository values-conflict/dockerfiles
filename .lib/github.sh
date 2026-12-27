#!/usr/bin/env bash
set -Eeuo pipefail

shopt -s inherit_errexit

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/fetch.sh"

# usage: github_api 'repos/foo/bar/releases/tags/v1.2.3' release || return 1
# puts the JSON from the GitHub API in the variable named by the second argument
# uses "$GH_TOKEN" (or "$GITHUB_TOKEN") when one is set, and works without one (at the much lower unauthenticated rate limit)
# a 404 returns 1 (so a hook can reject the candidate), and anything else unexpected (the network, a rate limit, a bad token) stops everything with an explanation
# (transient failures are retried, see "fetch.sh")
github_api() {
	local path="$1" token="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
	local url="https://api.github.com/$path"
	# (in a config on stdin, so that the token does not show up in the process list)
	local config=
	if [ -n "$token" ]; then
		config="header = \"Authorization: Bearer $token\""
	fi

	local tmp rc=0
	tmp="$(mktemp)"
	_fetch "$url" "$tmp" \
		--header 'Accept: application/vnd.github+json' \
		--header 'X-GitHub-Api-Version: 2022-11-28' \
		--config - <<<"$config" || rc="$?"
	local body
	body="$(< "$tmp")"
	rm -f "$tmp"
	if [ "$rc" -ne 0 ]; then
		echo >&2 "error: GitHub API request for '$path' failed (curl exit code $rc)"
		exit "$rc"
	fi

	case "$fetch_status" in
		200) ;;
		404) echo >&2 "github: '$path' not found"; return 1 ;;
		403 | 429)
			echo >&2 "error: GitHub API request for '$path' was refused ($fetch_status), most likely a rate limit"
			if [ -z "$token" ]; then
				echo >&2 'set GH_TOKEN to raise the limit'
			fi
			exit 1
			;;
		*) echo >&2 "error: GitHub API request for '$path' returned $fetch_status"; exit 1 ;;
	esac

	printf -v "$2" '%s' "$body"
}
