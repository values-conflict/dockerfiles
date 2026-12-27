#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/../.lib/fetch.sh"

# https://antigravity.google/cli/install.sh
base='https://antigravity-cli-auto-updater-974169037036.us-central1.run.app/manifests'

# (our Dockerfile only installs amd64 for now)
manifest="$(fetch "$base/linux_amd64.json")"

jq <<<"$manifest" --raw-output '
	if (.version // "" | test("^[0-9]+[.][0-9]+[.][0-9]+$")) and (.url // "" | startswith("https://")) and (.sha512 // "" | test("^[0-9a-f]{128}$")) then
		"antigravity: \(.version)"
	else
		error("unexpected manifest: \(.)")
	end
'

jq <<<"$manifest" --tab '{ version, url, sha512, arches: { amd64: {} } }' > versions.json
