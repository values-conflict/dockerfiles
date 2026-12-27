#!/usr/bin/env bash
set -Eeuo pipefail

shopt -s inherit_errexit

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/err.sh"

# getting things from the network, which fails now and then (a CDN which says "503 Backend.max_conn reached" is what made a step of the update workflow fail every few runs), so everything here retries what is transient
#   fetch URL [curl options]            prints what is there, and fails with a message about anything but success
#   fetch_optional URL [curl options]   the same, but something which is not there (404 or 410) is the exit status 44, and nothing is said about it
#   fetch_file URL FILE [curl options]  puts what is there in FILE, which is only touched when all of it has arrived
#   retry COMMAND [ARGS]                runs any other command which goes to the network again when it fails
# a transient failure (a timeout, a refused connection, or a 408, 429, 500, 502, 503, or 504) is tried again after a wait, up to FETCH_RETRIES (5) times, and says so, and nothing is said about a fetch which goes well
# the options are curl's, so "--header" and "--config -" (a config on stdin: where a token goes, so that it is not in a list of processes) work

# usage: _fetch URL FILE [curl options]
# puts the body in FILE and the HTTP status in "fetch_status" ("000" if there was none), and returns the exit code of curl
_fetch() {
	local url="$1" file="$2"; shift 2
	local rc=0
	fetch_status="$(
		curl \
			--no-progress-meter \
			--location \
			--max-time "${FETCH_MAX_TIME:-120}" \
			--retry "${FETCH_RETRIES:-5}" \
			--retry-delay "${FETCH_RETRY_DELAY:-2}" \
			--retry-connrefused \
			--output "$file" \
			--write-out '%{http_code}' \
			"$@" \
			"$url" \
			2> "$file.err"
	)" || rc="$?"
	# (what curl says when it retries, or gives up, and what it was fetching then)
	if [ -s "$file.err" ]; then
		sed -e "s|^|fetch $url: |" "$file.err" >&2
	fi
	rm -f "$file.err"
	return "$rc"
}

fetch_optional() {
	local url="$1"; shift
	local tmp rc=0
	tmp="$(mktemp)"
	_fetch "$url" "$tmp" "$@" || rc="$?"
	if [ "$rc" -ne 0 ]; then
		echo >&2 "error: fetching $url failed (curl exit code $rc)"
		rm -f "$tmp"
		return 1
	fi
	case "$fetch_status" in
		2??)
			rc=0
			cat "$tmp" || rc="$?"
			rm -f "$tmp"
			return "$rc"
			;;
		404 | 410)
			rm -f "$tmp"
			return 44
			;;
		*)
			echo >&2 "error: fetching $url failed (HTTP $fetch_status)"
			rm -f "$tmp"
			return 1
			;;
	esac
}

fetch() {
	local url="$1" rc=0
	fetch_optional "$@" || rc="$?"
	if [ "$rc" -eq 44 ]; then
		echo >&2 "error: fetching $url failed (HTTP $fetch_status: it is not there)"
		rc=1
	fi
	return "$rc"
}

fetch_file() {
	local url="$1" file="$2"; shift 2
	# (a file of its own, next to the one it is for, so that it replaces it all at once and never half of it)
	local tmp="$file.new.$$" rc=0
	_fetch "$url" "$tmp" "$@" || rc="$?"
	if [ "$rc" -ne 0 ]; then
		echo >&2 "error: fetching $url failed (curl exit code $rc)"
		rm -f "$tmp"
		return 1
	fi
	case "$fetch_status" in
		2??)
			mv -f "$tmp" "$file"
			;;
		*)
			echo >&2 "error: fetching $url failed (HTTP $fetch_status)"
			rm -f "$tmp"
			return 1
			;;
	esac
}

# usage: retry COMMAND [ARGS]
# runs a command which goes to the network (like "git ls-remote", which has retries of nothing of its own) again, after a wait which gets longer, when it fails: up to FETCH_RETRIES (5) more times
# there is no telling a transient failure from a permanent one by the exit code of such a command, so it is any of them, and it says so every time
retry() {
	local retries="${FETCH_RETRIES:-5}" delay="${FETCH_RETRY_DELAY:-2}" attempt=1 rc
	while true; do
		rc=0
		"$@" || rc="$?"
		if [ "$rc" -eq 0 ]; then
			return 0
		fi
		if [ "$attempt" -gt "$retries" ]; then
			return "$rc"
		fi
		echo >&2 "retry: '$*' failed with exit code $rc; trying again in $(( delay * attempt )) seconds ($(( retries - attempt + 1 )) more tries)"
		sleep "$(( delay * attempt ))"
		attempt="$(( attempt + 1 ))"
	done
}
