#!/usr/bin/env bash
set -Eeuo pipefail

timeout 5s sbx daemon stop || :

rm -rf ~/.local/state/sandboxes/sandboxes/sandboxd/sandboxd.{sock,pid} ~/.config/sandboxes/sandboxes/locks

exec "$@"
