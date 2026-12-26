#!/bin/sh
set -eu
image=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-ucd.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
root="$(pwd -P)"
printf 'A\302\251\302\256\303\237\342\200\234\342\200\235\n' > input.txt
printf 'A<copyright><registered><eszet><ldquo><rdquo>\n' > expected.txt
"$image" --build-root="$root" '--eval=(with-open-file (i "input.txt" :element-type (quote (unsigned-byte 8))) (with-open-file (o "actual.txt" :direction :output :element-type (quote (unsigned-byte 8)) :if-exists :supersede) (lispect:ucd-normalize-stream i o 1 1 1 1 1)))'
cmp expected.txt actual.txt
"$image" --build-root="$root" '--eval=(assert (handler-case (progn (with-open-file (i "input.txt" :element-type (quote (unsigned-byte 8))) (with-open-file (o "bad-count.txt" :direction :output :element-type (quote (unsigned-byte 8)) :if-exists :supersede) (lispect:ucd-normalize-stream i o 2 1 1 1 1))) nil) (error () t)))'
test ! -e bad-count.txt
printf 'A\342\200' > truncated.txt
"$image" --build-root="$root" '--eval=(assert (handler-case (progn (with-open-file (i "truncated.txt" :element-type (quote (unsigned-byte 8))) (with-open-file (o "bad-input.txt" :direction :output :element-type (quote (unsigned-byte 8)) :if-exists :supersede) (lispect:ucd-normalize-stream i o 0 0 0 0 0))) nil) (error () t)))'
test ! -e bad-input.txt
# The pinned SBCL source deliberately has no default branch for #xc2.
printf 'A\302\200B' > c2.txt
printf 'AB' > c2.expected
"$image" --build-root="$root" '--eval=(with-open-file (i "c2.txt" :element-type (quote (unsigned-byte 8))) (with-open-file (o "c2.actual" :direction :output :element-type (quote (unsigned-byte 8)) :if-exists :supersede) (lispect:ucd-normalize-stream i o 0 0 0 0 0)))'
cmp c2.expected c2.actual
# Arbitrary UTF-8 input uses the upstream byte filter, not the counted
# normalizer. Check NUL, ASCII 126, excluded 127, high bytes, cursor and append.
printf '\000A\176\177\200\377\303\237B\n' > arbitrary.txt
printf 'XA\176B\n' > arbitrary.expected
"$image" --build-root="$root" '--eval=(with-open-file (i "arbitrary.txt" :element-type (quote (unsigned-byte 8))) (assert (= (read-byte i) 0)) (with-open-file (o "arbitrary.actual" :direction :output :element-type (quote (unsigned-byte 8)) :if-exists :supersede) (write-byte 88 o) (lispect:ucd-filter-ascii-stream i o) (assert (null (read-byte i nil nil)))))'
cmp arbitrary.expected arbitrary.actual
: > empty.txt
"$image" --build-root="$root" '--eval=(with-open-file (i "empty.txt" :element-type (quote (unsigned-byte 8))) (with-open-file (o "empty.actual" :direction :output :element-type (quote (unsigned-byte 8)) :if-exists :supersede) (lispect:ucd-filter-ascii-stream i o)))'
cmp empty.txt empty.actual
"$image" --build-root="$root" '--eval=(assert (handler-case (progn (with-open-file (i "arbitrary.txt") (with-open-file (o "text-invalid.actual" :direction :output :element-type (quote (unsigned-byte 8)) :if-exists :supersede) (lispect:ucd-filter-ascii-stream i o))) nil) (type-error () t)))'
printf '%s\n' 'UCD normalization tests passed'
