#!/bin/sh
set -eu
image=$1
fixtures="$(pwd -P)/tests/cl-image"
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-reduce-stamp.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cp "$fixtures/reduce-timestamp.cl" .
touch -t 202612231010 input-a
touch -t 202612231020 input-b
touch -t 202612231030 output-a
touch -t 202612231040 output-b
"$image" --build-root="$work" --require-true reduce-timestamp.cl
