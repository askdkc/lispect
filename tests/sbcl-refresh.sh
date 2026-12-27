#!/bin/sh
# Exercise the full-scan cache without writing to the configured tree.
set -eu
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-refresh.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
tree="$work/private tree"
mkdir -p "$tree/obj/from-host"
object="$tree/obj/from-host/sample.lpc"
order="$work/arm64-stems.lisp-expr"
result="$work/arm64-checkpoint-refresh.lisp-expr"
printf '%s\n' '(stem 1 1 "src/sample.lisp" "obj/from-host/sample.lpc" ())' > "$order"
printf 'no matching operator\n' > "$object"
refresh() {
    /bin/zsh -f tools/sbcl-refresh.zsh "$work" "$tree" "${1:-$PWD/target/arm64/lispect}"
}
refresh "$@"
test -f "$result" && test ! -s "$result"
cp "$result.inputs" "$work/key"
refresh "$@"
cmp "$result.inputs" "$work/key"
printf 'damaged\n' > "$result"
refresh "$@"
test ! -s "$result"
# A newly matching object must go through the seal checker, even after
# restoring the old mtime. A failed scan must preserve the last selection.
printf 'pprint-logical-block\n' > "$work/replacement"
touch -r "$object" "$work/replacement"
mv "$work/replacement" "$object"
if refresh "$@" 2>"$work/error"; then exit 1; fi
grep -q 'invalid host cache' "$work/error"
test ! -s "$result"
echo 'Refresh cache reuse, output repair and object replacement passed'
