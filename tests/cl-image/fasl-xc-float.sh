#!/bin/sh
set -eu
image=$1
fixtures="$(pwd -P)/tests/cl-image"
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-fasl-xc-float.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cp "$fixtures"/fasl-xc-float*.cl .
"$image" --build-root="$work" '--eval=(load "fasl-xc-float-prelude.cl")' '--eval=(compile-file "fasl-xc-float.cl")'
test -s fasl-xc-float.lpc
mv fasl-xc-float.cl source.removed
"$image" --build-root="$work" '--eval=(load "fasl-xc-float-prelude.cl")' '--eval=(load "fasl-xc-float.lpc")' '--eval=(load "fasl-xc-float-read.cl")'
if "$image" --build-root="$work" '--eval=(load "fasl-xc-float-prelude.cl")' '--eval=(defmethod cl:make-load-form ((x sb-xc::single-float) &optional env) (declare (ignore x env)) (quote (list 1)))' '--eval=(load "fasl-xc-float.lpc")' >bad-method.log 2>&1; then
  cat bad-method.log; exit 1
fi
grep -F 'FASL cross-float method or layout mismatch' bad-method.log
if "$image" --build-root="$work" '--eval=(load "fasl-xc-float.lpc")' >missing.log 2>&1; then
  cat missing.log; exit 1
fi
grep -E 'FASL cross-float constructor missing/changed|FASL symbol identity changed' missing.log
