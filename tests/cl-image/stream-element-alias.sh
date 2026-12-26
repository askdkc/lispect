#!/bin/sh
set -eu
image=$1
src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
cd "$work"
"$image" --build-root="$work" --require-true "$src/assembly-unit-stream.cl"
printf '\000\101\200\376\377' >expected.bin
cmp expected.bin object.assem-obj-tmp
"$image" --build-root="$work" --require-true "$src/stream-element-alias.cl"
printf '\000\377\177\200' >expected.bin
cmp expected.bin nested.bin
printf ABC >expected.txt
cmp expected.txt text.txt
cat >type-source.lisp <<'LISP'
(defconstant assembly-unit-bits 8)
(deftype assembly-unit () `(unsigned-byte ,assembly-unit-bits))
LISP
"$image" --build-root="$work" --eval='(compile-file "type-source.lisp" :output-file "type-source.lpc")'
test -s type-source.lpc
rm type-source.lisp
cat >load.lisp <<'LISP'
(load "type-source.lpc")
(with-open-file (out #p"persistent.bin" :direction :output :if-exists :supersede :element-type 'assembly-unit)
  (assert (equal (stream-element-type out) '(unsigned-byte 8)))
  (write-sequence #(1 2 0 255) out))
t
LISP
"$image" --build-root="$work" --require-true load.lisp
printf '\001\002\000\377' >expected.bin
cmp expected.bin persistent.bin
cat >cycle.lisp <<'LISP'
(deftype recursive-a () 'recursive-b)
(deftype recursive-b () 'recursive-a)
(open #p"cycle-must-not-exist.bin" :direction :output :if-exists :supersede :element-type 'recursive-a)
t
LISP
if "$image" --build-root="$work" --require-true cycle.lisp; then exit 1; fi
test ! -e cycle-must-not-exist.bin
cat >wide.lisp <<'LISP'
(deftype sixteen-bit-unit () '(unsigned-byte 16))
(open #p"wide-must-not-exist.bin" :direction :output :if-exists :supersede :element-type 'sixteen-bit-unit)
t
LISP
if "$image" --build-root="$work" --require-true wide.lisp; then exit 1; fi
test ! -e wide-must-not-exist.bin
