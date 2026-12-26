#!/bin/sh
set -eu
image=$1
fixtures=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-late-layout.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp "$fixtures/fasl-layout-prelude.cl" "$work/prelude.cl"
cp "$fixtures/fasl-late-layout-unit.cl" "$work/unit.cl"
cd "$work"
"$image" --build-root="$work" prelude.cl '--eval=(compile-file "unit.cl" :output-file "unit.lpc")'
mv unit.cl unit.source-removed
"$image" --build-root="$work" prelude.cl '--eval=(assert (not (sb-kernel::find-classoid (quote sb-kernel::late))))' '--eval=(load "unit.lpc")' '--eval=(assert (eq sb-kernel::*late* (sb-kernel::saved-late-layout)))' '--eval=(assert (every (lambda (x) (eq x sb-kernel::*late*)) (sb-kernel::saved-two-layouts)))'
