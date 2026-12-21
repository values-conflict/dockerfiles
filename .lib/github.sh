#!/usr/bin/env bash
set -Eeuo pipefail

shopt -s inherit_errexit

# usage: github_api 'repos/foo/bar/releases/tags/v1.2.3' release || return 1
# puts the JSON from the GitHub API in the variable named by the second argument
# uses "$GH_TOKEN" (or "$GITHUB_TOKEN") when one is set, and works without one (at the much lower unauthenticated rate limit)
# a 404 returns 1 (so a hook can reject the candidate), and anything else unexpected (the network, a rate limit, a bad token) stops everything with an explanation
github_api() {
	local path="$1" token="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
	local -a curl=(
		curl
		--silent --show-error --location --max-time 60
		--header 'Accept: application/vnd.github+json'
		--header 'X-GitHub-Api-Version: 2022-11-28'
		--write-out '\n%{http_code}'
	)
	# (in a config on stdin, so that the token does not show up in the process list)
	local config=
	if [ -n "$token" ]; then
		config="header = \"Authorization: Bearer $token\""
	fi

	local body rc=0
	body="$("${curl[@]}" --config - "https://api.github.com/$path" <<<"$config")" || rc="$?"
	if [ "$rc" -ne 0 ]; then
		echo >&2 "error: GitHub API request for '$path' failed (curl $rc)"
		exit "$rc"
	fi

	local status="${body##*$'\n'}"
	body="${body%$'\n'*}"
	case "$status" in
		200) ;;
		404) echo >&2 "github: '$path' not found"; return 1 ;;
		403 | 429)
			echo >&2 "error: GitHub API request for '$path' was refused ($status), most likely a rate limit"
			if [ -z "$token" ]; then
				echo >&2 'set GH_TOKEN to raise the limit'
			fi
			exit 1
			;;
		*) echo >&2 "error: GitHub API request for '$path' returned $status"; exit 1 ;;
	esac

	printf -v "$2" '%s' "$body"
}
