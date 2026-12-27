#!/bin/sh
set -eu
tree=$1
image=$2
lispect=$3
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-walks.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
sh tools/sbcl-direct.sh "$tree" "$image" "$lispect" forms compiler/sbcl/arm64-host-walks.lisp-expr >"$work/named.cl"
# The host compiler entry points are installed only after SB-COLD setup.
# The standalone check uses the same transformer definitions.
sed '/^(lispect-inline-edges /,$d' compiler/sbcl/arm64-ir1-inline.cl >"$work/inline.cl"
"$image" "--eval=(load \"$work/inline.cl\")" \
  '--eval=(load "compiler/sbcl/arm64-recursive-fold.cl")' \
  '--eval=(load "compiler/sbcl/arm64-keyword-cycle.cl")' \
  "--eval=(load \"$work/named.cl\")" \
  '--eval=(assert (load "tests/cl-image/host-walks.cl"))'
