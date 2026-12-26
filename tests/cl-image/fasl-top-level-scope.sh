#!/bin/sh
set -eu
image=$1
fixtures="$(pwd -P)/tests/cl-image"
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-fasl-top-level.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cp "$fixtures/fasl-top-level-scope.cl" source.cl
"$image" --build-root="$work" '--eval=(compile-file "source.cl")' \
 '--eval=(assert (= *compile-scope-marker* 42))' \
 '--eval=(assert (not (boundp (quote *load-scope-marker*))))' \
 '--eval=(assert (not (macro-function (quote local-value))))'
test -s source.lpc
mv source.cl source.removed
"$image" --build-root="$work" '--eval=(load "source.lpc")' \
 '--eval=(assert (not (boundp (quote *compile-scope-marker*))))' \
 '--eval=(assert (not (boundp (quote *compile-only-table*))))' \
 '--eval=(assert (= 42 (compile-only-macro-function t)))' \
 '--eval=(assert (= 19 (compile-only-macro-function nil)))' \
 '--eval=(assert (= 42 (case-local-macro t) (optional-local-macro)))' \
 '--eval=(assert (= 0 (case-local-macro nil)))' \
 '--eval=(assert (not (boundp (quote *wrapped-table*))))' \
 '--eval=(assert (= 73 (wrapped-function)))' \
 '--eval=(assert (not (boundp (quote *warm-table*))))' \
 '--eval=(assert (= 83 (warm-function)))' \
 '--eval=(assert (= 6 (tagbody-from-fasl 3)))' \
 '--eval=(assert (null (get (quote cache-key) (quote compile-only-table))))' \
 '--eval=(assert (= 73 (cache-dependent-function)))' \
 '--eval=(assert (= *load-scope-marker* 42 (scoped-function)))' \
 '--eval=(assert (= 17 (symbol-scope-function)))' \
 '--eval=(assert (not (macro-function (quote local-value))))' \
 '--eval=(let ((v (make-last-child :value 1 :extra 2 :other 3 :final 4))) (assert (and (parent-p v) (child-p v) (grandchild-p v) (last-child-p v))) (assert (= 1 (parent-value v))) (assert (= 4 (last-child-final v))))'
