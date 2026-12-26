#!/bin/sh
set -eu
image=$1
src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
(cd "$work"; "$image" --build-root="$work" "$src/octet-validation.cl" >stdout.log)
cmp "$src/octet-validation.expected" "$work/stdout.log"
