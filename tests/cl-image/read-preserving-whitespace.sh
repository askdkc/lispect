#!/bin/sh
set -eu
image=$1
src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
cd "$work"
printf 'alpha  \n(beta) \n' >forms.lisp
printf '(alpha' >incomplete.lisp
printf ';end of file comment\n' >comment.lisp
printf 'alpha  beta' >atoms.lisp
printf '#+nil alpha\n' >suppressed.lisp
printf '"abc' >incomplete-string.lisp
printf '#|partial' >incomplete-block.lisp
"$image" --build-root="$work" --require-true "$src/read-preserving-whitespace.cl"
