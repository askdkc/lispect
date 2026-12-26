#!/bin/sh
set -eu
image=$1
fixtures=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-fasl-special.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp "$fixtures/fasl-special-prelude.cl" "$work/prelude.cl"
cp "$fixtures/fasl-special-unit.cl" "$work/unit.cl"
cd "$work"
"$image" --build-root="$work" prelude.cl '--eval=(compile-file "unit.cl" :output-file "unit.lpc")'
mv unit.cl unit.source-removed
"$image" --build-root="$work" prelude.cl '--eval=(load "unit.lpc")' '--eval=(assert (= 42 (test-special::caller 42)))' '--eval=(assert (equal (test-special::caller-nested 7) (quote (7 8 7))))' '--eval=(assert (not (boundp (quote sb-vm::*adjustable-vectors*))))'
