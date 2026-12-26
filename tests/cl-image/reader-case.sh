#!/bin/sh
set -eu
image=$1
fixtures=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-reader-case.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp "$fixtures/reader-case-prelude.cl" "$work/prelude.cl"
cp "$fixtures/reader-case-check.cl" "$work/check.cl"
cp "$fixtures/reader-case-unit.cl" "$work/unit.cl"
cd "$work"
"$image" prelude.cl '--eval=(load "check.cl")' '--eval=(assert (handler-case (progn (read-from-string "CASE-PORT:|not-exported|") nil) (reader-error () t)))' '--eval=(assert (handler-case (progn (read-from-string "CASE-PORT::|A|:B") nil) (reader-error () t)))'
"$image" --build-root="$work" prelude.cl '--eval=(compile-file "unit.cl" :output-file "unit.lpc")'
mv unit.cl unit.source-removed
"$image" --build-root="$work" prelude.cl '--eval=(load "unit.lpc")' '--eval=(assert (equal (case-port-symbols) (list (intern "List" "CASE-PORT") (intern "List*" "CASE-PORT") (intern "a:b" "CASE-PORT"))))'
