#!/usr/bin/env bash
set -Eeuo pipefail

# usage: plan.sh | jq .strategy | run.sh
# runs every step of every job in a strategy, one after another, for use outside a GHA matrix (locally, or in an update job)

script="$(jq --raw-output '
	.matrix.include[].runs
	| .prepare, .pull, .build, .history, .test, .images
	| "(\n\(.)\n)"
')"

exec bash -Eeuo pipefail -x -c "$script"
