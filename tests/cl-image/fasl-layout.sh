#!/bin/sh
set -eu
image=$1
fixtures=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-layout.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp "$fixtures/fasl-layout-prelude.cl" "$work/prelude.cl"
cp "$fixtures/fasl-layout-unit.cl" "$work/unit.cl"
cd "$work"
"$image" --build-root="$work" prelude.cl '--eval=(compile-file "unit.cl" :output-file "unit.lpc")'
mv unit.cl unit.source-removed
"$image" --build-root="$work" prelude.cl '--eval=(load "unit.lpc")' '--eval=(assert (eq sb-kernel::*child* (sb-kernel::saved-layout)))' '--eval=(assert (eq sb-kernel::*base* (aref (sb-kernel::layout-inherits (sb-kernel::saved-layout)) 0)))'
"$image" --build-root="$work" prelude.cl '--eval=(setf (sb-kernel::layout-bitmap sb-kernel::*child*) -2)' '--eval=(assert (handler-case (progn (load "unit.lpc") nil) (error () t)))' '--eval=(assert (not (fboundp (quote sb-kernel::saved-layout))))'
"$image" --build-root="$work" prelude.cl '--eval=(remhash (quote sb-kernel::child) sb-kernel::*registry*)' '--eval=(assert (handler-case (progn (load "unit.lpc") nil) (error () t)))' '--eval=(assert (not (fboundp (quote sb-kernel::saved-layout))))'
