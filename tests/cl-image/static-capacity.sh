#!/bin/sh
set -eu
driver=$1
ordinary=$2
image=$3
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-static-capacity.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
section_size() {
    otool -l "$1" | awk '/sectname __lispect$/ { seen=1; next } seen && /size / { print $2; exit }'
}
test "$(section_size "$ordinary")" = 0x0000000000400000
capacity=$(section_size "$image")
test "$capacity" = 0x0000000001000000
"$driver" assembly runtime/heap.lisp runtime/values.lisp runtime/io.lisp runtime/console.lisp runtime/process.lisp runtime/image.lisp > "$work/runtime.s"
env MACOSX_DEPLOYMENT_TARGET=13.0 as -arch arm64 -o "$work/runtime.o" "$work/runtime.s"
ld -arch arm64 -platform_version macos 13.0 13.0 -syslibroot "$(xcrun --show-sdk-path)" -lSystem -no_uuid -o "$work/runtime" "$work/runtime.o"
awk -v words="$((capacity / 4))" \
    'BEGIN { print "// lispect-arm64-v1"; printf "%.0f\n",335544321; printf "%.0f\n",3596551104; for (i=2; i<words; i++) print 0 }' \
    > "$work/exact.words"
# The real first two ARM64 words are an unconditional branch and RET.
# Decimal formatting must not use scientific notation.
sed -n '1,3p' "$work/exact.words"
"$work/runtime" "$work/exact" < "$work/exact.words"
codesign --verify --strict "$work/exact"
{ cat "$work/exact.words"; printf '0\n'; } > "$work/overflow.words"
if "$work/runtime" "$work/overflow" < "$work/overflow.words" > "$work/error.log" 2>&1; then
    echo 'oversized CL image unexpectedly accepted' >&2
    exit 1
fi
grep -q 'E_BUILD: invalid ARM64 image' "$work/error.log"
test ! -e "$work/overflow"
printf '%s\n' 'CL-only 16 MiB static image boundary passed'
