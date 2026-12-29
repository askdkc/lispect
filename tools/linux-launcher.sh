#!/bin/sh
set -eu
root=$(dirname "$(dirname "$(readlink -f "$0")")")
export LISPECT_RUNTIME_DIR="${LISPECT_RUNTIME_DIR:-$root/compiler}"
exec "$root/lispect" "$@"
