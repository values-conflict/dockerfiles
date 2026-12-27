#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/../.lib/fetch.sh"

fetch_file 'https://pi.dev/api/latest-version' versions.json.new

jq --raw-output '
	if .ok and .version and .packageName then
		"\(.packageName): \(.version)"
	else
		error("either not OK or missing version/packageName!\n\(.)")
	end
' versions.json.new

jq --tab '.' versions.json.new > versions.json
rm versions.json.new
