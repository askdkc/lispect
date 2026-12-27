#!/bin/sh
set -eu
driver=$1
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
(cd "$root"; "$driver" assembly runtime/heap.lisp runtime/values.lisp runtime/io.lisp runtime/console.lisp runtime/process.lisp runtime/image.lisp tests/cl-image/runtime-indexed-load.lisp > "$work/runtime.s")
body() { awk -v label="_rt_$1:" '$0==label{p=1;next} p&&/^_rt_/{exit} p&&/^\.zerofill/{exit} p{print}' "$work/runtime.s"; }
printf 'ldr x0,[x0,x1]\nret\n' > "$work/expected"
body field > "$work/field"
cmp "$work/expected" "$work/field"
body indexed_probe > "$work/probe"
cmp "$work/expected" "$work/probe"
for name in indexed_swapped indexed_constant indexed_narrow indexed_effect; do
  body "$name" > "$work/$name"
  grep -q '^stp x29,x30' "$work/$name"
done
# A caller may inline a verified load. The store preceding INDEXED_EFFECT
# must still run through the original call.
body indexed_caller > "$work/caller"
grep -Fxq 'ldr x0,[x0,x1]' "$work/caller"
if grep -q 'bl _rt_indexed_probe' "$work/caller"; then exit 1; fi
body indexed_checked > "$work/checked"
grep -Fxq 'bl _rt_indexed_effect' "$work/checked"
