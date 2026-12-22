#!/usr/bin/env bash
set -Eeuo pipefail

# usage: base-arches.sh image [image ...]
# prints { "<image>": [ bashbrew architecture, ... ], ... } for every image, as the registry it is on says
# (see "tags.jq" for how a platform becomes an architecture)
# if Docker is logged in to the registry (a login in "$DOCKER_CONFIG/config.json", or in the credential helper it names), that login is used, and otherwise the pull is anonymous, which is all a public base image needs

dir="$(readlink -ve "$BASH_SOURCE")"
dir="$(dirname "$dir")"
libs="$dir/../../.lib"

accept='application/vnd.oci.image.index.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json'

# usage: registry_credentials registry
# prints "user:secret" if Docker is logged in to the registry, and nothing if not
registry_credentials() {
	local registry="$1"

	local config="${DOCKER_CONFIG:-$HOME/.docker}/config.json"
	[ -r "$config" ] || return 0

	# (Docker Hub is "https://index.docker.io/v1/" in a config, whatever host we talk to)
	local keys
	case "$registry" in
		registry-1.docker.io | index.docker.io | docker.io) keys='["https://index.docker.io/v1/","index.docker.io","docker.io","registry-1.docker.io"]' ;;
		*) keys="$(jq --null-input --compact-output --arg registry "$registry" '[ $registry, "https://\($registry)" ]')" || return "$?" ;;
	esac

	# the first match wins: a helper for this very registry, then a login saved in the config itself, then the default helper
	local found kind value server
	found="$(
		jq --raw-output --argjson keys "$keys" '
			. as $c
			| [
				(
					$keys[] as $key
					| if $c.credHelpers[$key]? then
						[ "helper", $c.credHelpers[$key], $key ]
					elif $c.auths[$key].auth? then
						[ "auth", $c.auths[$key].auth, $key ]
					else empty end
				),
				(if $c.credsStore then [ "helper", $c.credsStore, $keys[0] ] else empty end)
			]
			| first // empty
			| @tsv
		' "$config"
	)" || return "$?"
	[ -n "$found" ] || return 0
	IFS=$'\t' read -r kind value server <<<"$found"

	case "$kind" in
		auth)
			base64 --decode <<<"$value"
			;;
		helper)
			local creds
			if ! creds="$("docker-credential-$value" get <<<"$server" 2>/dev/null)"; then
				# (a helper which has nothing for us is not an error: the pull is anonymous then)
				return 0
			fi
			local user
			user="$(jq <<<"$creds" --raw-output '.Username')" || return "$?"
			if [ "$user" = '<token>' ]; then
				echo >&2 "warning: the login for '$registry' is an identity token, which is not supported here, so the pull is anonymous"
				return 0
			fi
			jq <<<"$creds" --raw-output '"\(.Username):\(.Secret)"'
			;;
	esac
}

# usage: curl_config user:secret
# prints a curl config which logs in with that (so that it is not in the arguments of curl, where everyone can see it)
curl_config() {
	local login="$1"
	login="${login//\\/\\\\}"
	login="${login//\"/\\\"}"
	printf 'user = "%s"\n' "$login"
}

# usage: fetch registry repo token login path
# (the token is a bearer token, the login is "user:secret" for basic authentication, and both can be empty)
fetch() {
	local registry="$1" repo="$2" token="$3" login="$4" path="$5"
	local -a auth=()
	if [ -n "$token" ]; then
		auth=( --header "Authorization: Bearer $token" )
	fi
	local config=
	if [ -n "$login" ]; then
		config="$(curl_config "$login")"
	fi
	curl --fail --silent --show-error --location --max-time 60 "${auth[@]}" --config - --header "Accept: $accept" "https://$registry/v2/$repo/$path" <<<"$config"
}

image_arches() {
	local image="$1"

	local name="$image" reference='latest'
	if [[ "$image" == *@* ]]; then
		name="${image%%@*}"
		reference="${image#*@}"
	elif [[ "${image##*/}" == *:* ]]; then
		name="${image%:*}"
		reference="${image##*:}"
	fi

	# a first component which looks like a host is a registry, anything else is Docker Hub (where "foo" is "library/foo")
	local registry='registry-1.docker.io' repo="$name" first="${name%%/*}"
	if [[ "$name" == */* && ( "$first" == *.* || "$first" == *:* || "$first" == localhost ) ]]; then
		registry="$first"
		repo="${name#*/}"
	elif [[ "$name" != */* ]]; then
		repo="library/$name"
	fi

	# what the registry wants (if anything) is said in answer to the very request we are about to make
	local headers challenge token= login=
	headers="$(curl --silent --show-error --head --max-time 60 "https://$registry/v2/$repo/manifests/$reference")" || return "$?"
	challenge="$(grep -i '^www-authenticate:' <<<"$headers" || :)"
	if [ -n "$challenge" ]; then
		login="$(registry_credentials "$registry")" || return "$?"
	fi
	if [[ "$challenge" =~ [Bb]earer && "$challenge" =~ realm=\"([^\"]+)\" ]]; then
		local realm="${BASH_REMATCH[1]}" service=
		if [[ "$challenge" =~ service=\"([^\"]+)\" ]]; then
			service="${BASH_REMATCH[1]}"
		fi
		local tokenJson config=
		if [ -n "$login" ]; then
			config="$(curl_config "$login")"
		fi
		tokenJson="$(curl --fail --silent --show-error --max-time 60 --get --config - --data-urlencode "service=$service" --data-urlencode "scope=repository:$repo:pull" "$realm" <<<"$config")" || return "$?"
		token="$(jq <<<"$tokenJson" --raw-output '.token // .access_token // empty')" || return "$?"
		# (the token is what the registry wants from here on)
		login=
	fi

	local manifest
	manifest="$(fetch "$registry" "$repo" "$token" "$login" "manifests/$reference")" || return "$?"

	# an index lists its platforms, and a lone manifest has only the one its config says
	if [ "$(jq <<<"$manifest" 'has("manifests")')" = 'true' ]; then
		jq <<<"$manifest" -L "$libs" --compact-output 'include "tags"; [ .manifests[].platform // empty | platform_arch // empty ] | unique'
	else
		local config digest
		digest="$(jq <<<"$manifest" --raw-output '.config.digest')" || return "$?"
		config="$(fetch "$registry" "$repo" "$token" "$login" "blobs/$digest")" || return "$?"
		jq <<<"$config" -L "$libs" --compact-output 'include "tags"; [ platform_arch // empty ]'
	fi
}

result='{}'
for image; do
	arches="$(image_arches "$image")" || { echo >&2 "error: could not get the architectures of '$image'"; exit 1; }
	if [ "$arches" = '[]' ]; then
		echo >&2 "error: '$image' has no architectures we know"
		exit 1
	fi
	result="$(jq <<<"$result" --compact-output --arg image "$image" --argjson arches "$arches" '.[$image] = $arches')"
done
printf '%s\n' "$result"
