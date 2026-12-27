#!/usr/bin/env bash
set -Eeuo pipefail

source "$(dirname "$(readlink -ve "$BASH_SOURCE")")/../../.lib/err.sh"

# usage: plan.sh | jq .strategy | run.sh [runner]
# runs every step of every job in a strategy, one after another, for use outside a GHA matrix (locally, or in an update job)
# with a runner (like "ubuntu-latest"), only the jobs which are for that runner are run, since the others are for another architecture and would fail here

os="${1:-}"

script="$(jq --raw-output --arg os "$os" '
	.matrix.include[]
	| select($os == "" or .os == $os)
	| .runs
	| .prepare, .pull, .build, .history, .test, .images
	| "(\n\(.)\n)"
')"

exec bash -Eeuo pipefail -x -c "$script"
