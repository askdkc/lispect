#!/bin/sh
# The native reader uses 64 KiB blocks and a shared 256-entry byte table.
set -eu
image=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-arm64-input.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
perl -e 'print pack("C*",0..255) x 256, "\0\xff"' > block.bin
# Split a three-byte source character across two reads.
prefix='(assert (equal "'
printf '%*s%s朝" "朝"))\n' "$((65535 - ${#prefix}))" '' "$prefix" > split.cl
"$image" --build-root="$(pwd -P)" '--eval=(load "split.cl")' \
  '--eval=(with-open-file (f "block.bin" :element-type (quote (unsigned-byte 8)))
            (dotimes (i 256) (assert (= i (read-byte f))))
            (file-position f 65535)
            (assert (= 255 (read-byte f)))
            (assert (= 0 (read-byte f)))
            (assert (= 255 (read-byte f)))
            (assert (eq :end (read-byte f nil :end))))'
