#!/bin/sh
set -eu
image=$1
fixtures="$(pwd -P)/tests/cl-image"
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-fasl-xc-complex.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cp "$fixtures"/fasl-xc-complex*.cl "$fixtures"/fasl-xc-float-prelude.cl .
"$image" --build-root="$work" '--eval=(load "fasl-xc-complex-prelude.cl")' '--eval=(compile-file "fasl-xc-complex.cl")'
test -s fasl-xc-complex.lpc
mv fasl-xc-complex.cl source.removed
"$image" --build-root="$work" '--eval=(load "fasl-xc-complex-prelude.cl")' '--eval=(load "fasl-xc-complex.lpc")' '--eval=(load "fasl-xc-complex-read.cl")'
if "$image" --build-root="$work" '--eval=(load "fasl-xc-complex-prelude.cl")' '--eval=(defmethod cl:make-load-form ((x sb-impl::complexnum) &optional env) (declare (ignore x env)) (quote (list 1)))' '--eval=(load "fasl-xc-complex.lpc")' >bad-method.log 2>&1; then
  cat bad-method.log; exit 1
fi
grep -F 'FASL cross-complex method or layout mismatch' bad-method.log
if "$image" --build-root="$work" '--eval=(load "fasl-xc-complex-prelude.cl")' '--eval=(defun sb-xc::complex (a b) (declare (ignore a b)) (sb-impl::%make-complexnum 1 1))' '--eval=(load "fasl-xc-complex.lpc")' >bad-ctor.log 2>&1; then
  cat bad-ctor.log; exit 1
fi
grep -F 'FASL cross-complex method or layout mismatch' bad-ctor.log
