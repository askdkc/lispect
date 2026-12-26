#!/bin/sh
set -eu
image=$1
fixtures="$(pwd -P)/tests/cl-image"
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-fasl-closure.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cp "$fixtures"/fasl-closure*.cl .
"$image" --build-root="$work" '--eval=(compile-file "fasl-closure.cl")'
test -s fasl-closure.lpc
mv fasl-closure.cl source.removed
"$image" --build-root="$work" '--eval=(load "fasl-closure.lpc")' '--eval=(load "fasl-closure-read.cl")'
