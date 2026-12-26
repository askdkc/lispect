#!/bin/sh
set -eu
image=$1
fixtures="$(pwd -P)/tests/cl-image"
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-struct-fasl.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cp "$fixtures"/fasl-structure*.cl .
"$image" --build-root="$work" '--eval=(load "fasl-structure-prelude.cl")' '--eval=(compile-file "fasl-structure.cl")'
test -s fasl-structure.lpc
mv fasl-structure.cl source.removed
"$image" --build-root="$work" '--eval=(load "fasl-structure-prelude.cl")' '--eval=(load "fasl-structure.lpc")' '--eval=(load "fasl-structure-read.cl")'
reject_load() {
  expected=$1; shift
  if "$image" --build-root="$work" "$@" '--eval=(load "fasl-structure.lpc")' >reject.log 2>&1; then
    cat reject.log; exit 1
  fi
  grep -F "$expected" reject.log
}
reject_load 'FASL structure layout missing/changed'
sed 's/(defstruct saved-slot item next)/(defstruct saved-slot next item)/' fasl-structure-prelude.cl > changed.cl
reject_load 'FASL structure layout missing/changed' '--eval=(load "changed.cl")'
reject_load 'FASL structure method missing/changed' '--eval=(defstruct saved-slot item next)'
printf '%s\n' "(defparameter *bad* '#.(make-unsaved-slot :item 1))" > unsaved.cl
if "$image" --build-root="$work" '--eval=(defstruct unsaved-slot item)' '--eval=(compile-file "unsaved.cl")' >reject.log 2>&1; then
 cat reject.log; exit 1
fi
grep -F 'FASL structure without verified save-slots method' reject.log
test ! -e unsaved.lpc
