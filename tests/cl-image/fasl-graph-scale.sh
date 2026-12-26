#!/bin/sh
# Large graph exercises both identity and scalar references. Do not impose
# a wall-clock threshold on this correctness test.
set -eu
image=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-fasl-scale.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
awk 'BEGIN {
  printf "(defparameter *fasl-bench* \047#(#1=(a . b) #1# #2=\"same\" #2# \"same\" (a . b) #3=(cycle . #3#) (1 . 2)"
  for(i=0;i<3000;i++) printf " (%d . %d)", i, i+4000
  print "))"
}' > graph.cl
"$image" --build-root="$work" '--eval=(compile-file "graph.cl")'
test -s graph.lpc
mv graph.cl source.removed
"$image" --build-root="$work" '--eval=(load "graph.lpc")' \
  '--eval=(assert (= (length *fasl-bench*) 3008))' \
  '--eval=(assert (eq (aref *fasl-bench* 0) (aref *fasl-bench* 1)))' \
  '--eval=(assert (eq (aref *fasl-bench* 2) (aref *fasl-bench* 3)))' \
  '--eval=(assert (not (eq (aref *fasl-bench* 0) (aref *fasl-bench* 5))))' \
  '--eval=(assert (not (eq (aref *fasl-bench* 2) (aref *fasl-bench* 4))))' \
  '--eval=(assert (eq (cdr (aref *fasl-bench* 6)) (aref *fasl-bench* 6)))' \
  '--eval=(assert (equal (aref *fasl-bench* 3007) (quote (2999 . 6999))))'

# 24 groups of 1024 distinct pairs require over 64K graph nodes, while
# each individual vector remains below the existing per-object edge cap.
awk 'BEGIN {
  printf "(defparameter *large-graph* \047#("
  for(g=0;g<24;g++) {
    printf "#("
    for(j=0;j<1024;j++) {i=g*1024+j;printf " (%d . %d)", i, i+100000}
    printf ")"
  }
  print "))"
}' > large.cl
"$image" --build-root="$work" '--eval=(compile-file "large.cl")'
test -s large.lpc
mv large.cl large.source-removed
"$image" --build-root="$work" '--eval=(load "large.lpc")' \
  '--eval=(assert (= (length *large-graph*) 24))' \
  '--eval=(dotimes (g 24) (assert (= (length (aref *large-graph* g)) 1024)) (dotimes (j 1024) (let ((i (+ (* g 1024) j))) (assert (equal (aref (aref *large-graph* g) j) (cons i (+ i 100000)))))))'
# Valid outer checksum, invalid object count (262145) must still be rejected.
# The previous count and new count both occupy three unsigned varint bytes.
perl -MDigest::SHA=sha256_hex -e 'local $/; my $f=<>; my $p=substr($f,69); $p =~ s/(\x05LPCG1)[\x80-\xff][\x80-\xff][\x00-\x7f]/$1\x81\x80\x10/ or die "graph header absent"; print "LPCF2",sha256_hex(unpack("H*",$p)),$p' large.lpc > over-limit.lpc
"$image" --build-root="$work" '--eval=(assert (handler-case (progn (load "over-limit.lpc") nil) (file-error () t)))' '--eval=(assert (not (boundp (quote *large-graph*))))'
