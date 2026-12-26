#!/bin/sh
set -eu
driver=$1
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
(cd "$root"; "$driver" assembly runtime/heap.lisp runtime/values.lisp runtime/io.lisp runtime/console.lisp runtime/process.lisp runtime/image.lisp tests/cl-image/runtime-state-access.lisp > "$work/runtime.s")
body() { awk -v label="_rt_$1:" '$0==label{p=1;next} p&&/^_rt_/{exit} p&&/^\.zerofill/{exit} p{print}' "$work/runtime.s"; }
printf 'adrp x1,_state@PAGE\nadd x1,x1,_state@PAGEOFF\nldr x0,[x1,x0]\nret\n' > "$work/load"
printf 'adrp x2,_state@PAGE\nadd x2,x2,_state@PAGEOFF\nadd x0,x2,x0\nstr x1,[x0]\nret\n' > "$work/store"
for name in global state_load_probe; do body "$name" > "$work/$name"; cmp "$work/load" "$work/$name"; done
for name in save state_store_probe; do body "$name" > "$work/$name"; cmp "$work/store" "$work/$name"; done
for name in state_load_narrow state_load_const state_load_effect state_store_swapped; do body "$name" > "$work/$name"; grep -q '^stp x29,x30' "$work/$name"; done
