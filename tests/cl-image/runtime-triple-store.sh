#!/bin/sh
set -eu
driver=$1
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
(cd "$root"; "$driver" assembly runtime/heap.lisp runtime/values.lisp runtime/io.lisp runtime/console.lisp runtime/process.lisp runtime/image.lisp tests/cl-image/runtime-triple-store.lisp > "$work/runtime.s")
body() { awk -v label="_rt_$1:" '$0==label{p=1;next} p&&/^_rt_/{exit} p&&/^\.zerofill/{exit} p{print}' "$work/runtime.s"; }
printf 'str x1,[x0]\nstr x2,[x0,#8]\nstr x3,[x0,#16]\nmov x0,#0\nret\n' > "$work/expected"
for name in value triple_store_probe; do body "$name" > "$work/$name"; cmp "$work/expected" "$work/$name"; done
for name in triple_store_wrong_offset triple_store_wrong_value triple_store_return triple_store_extra; do body "$name" > "$work/$name"; grep -q '^stp x29,x30' "$work/$name"; done
