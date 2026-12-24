#!/bin/sh
set -eu
image=$1
fixtures="$(pwd -P)/tests/cl-image"
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-fasl.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/root"
cd "$work"
root="$(pwd -P)/root"
cp "$fixtures/fasl-data.cl" root/data.cl
"$image" --build-root="$root" '--eval=(compile-file "root/data.cl" :output-file "root/data.lpc")'
# The actual SBCL host compiles into <object>-tmp then promotes it.
cp "$fixtures/fasl-data.cl" root/promote.cl
"$image" --build-root="$root" "--eval=(compile-file \"root/promote.cl\" :output-file \"$root/promote.lpc-tmp\")" \
  "--eval=(rename-file \"$root/promote.lpc-tmp\" \"$root/promote.lpc\")" \
  "--eval=(assert (not (probe-file \"$root/promote.lpc-tmp\")))" \
  "--eval=(assert (probe-file \"$root/promote.lpc\"))"
test ! -e root/promote.lpc-tmp
test -s root/promote.lpc
mv root/promote.cl root/promote.source-removed
"$image" --build-root="$root" '--eval=(load "root/promote.lpc")' "--eval=(load \"$fixtures/fasl-data-read.cl\")"
test -s root/data.lpc
mv root/data.cl root/data.source-removed
"$image" --build-root="$root" '--eval=(load "root/data.lpc")' "--eval=(load \"$fixtures/fasl-data-read.cl\")"
cp root/data.lpc root/bad.lpc
printf '\001' >> root/bad.lpc
"$image" --build-root="$root" '--eval=(assert (handler-case (progn (load "root/bad.lpc") nil) (file-error () t)))'
"$image" '--eval=(assert (handler-case (progn (load "root/data.lpc") nil) (file-error () t)))'
cp root/data.lpc root/corrupt.lpc
printf '\000' | dd of=root/corrupt.lpc bs=1 seek=80 count=1 conv=notrunc 2>/dev/null
"$image" --build-root="$root" '--eval=(assert (handler-case (progn (load "root/corrupt.lpc") nil) (file-error () t)))'
cp "$fixtures/fasl-eval-when.cl" root/when.cl
"$image" --build-root="$root" '--eval=(compile-file "root/when.cl" :output-file "root/when.lpc")' '--eval=(assert (= *compile-marker* 17))' '--eval=(assert (= *nested* 5))' '--eval=(assert (not (boundp (quote *load-marker*))))'
test -s root/when.lpc
mv root/when.cl root/when.source-removed
"$image" --build-root="$root" '--eval=(load "root/when.lpc")' "--eval=(load \"$fixtures/fasl-eval-when-read.cl\")"
cp "$fixtures/fasl-package.cl" root/pkg.cl
"$image" --build-root="$root" '--eval=(compile-file "root/pkg.cl")'
test -s root/pkg.lpc
mv root/pkg.cl root/pkg.source-removed
# A well-formed checksum cannot authorize an undeclared package shell.
perl -MDigest::SHA=sha256_hex -e 'local $/; my $f=<>; my $p=substr($f,69); $p =~ s/fasl-example/fake-example/ or die "manifest not found"; print "LPCF2",sha256_hex(unpack("H*",$p)),$p' root/pkg.lpc > root/bad-package.lpc
"$image" --build-root="$root" '--eval=(assert (handler-case (progn (load "root/bad-package.lpc") nil) (file-error () t)))' '--eval=(assert (not (find-package "FAKE-EXAMPLE")))' '--eval=(assert (not (find-package "FASL-EXAMPLE")))'
"$image" --build-root="$root" '--eval=(load "root/pkg.lpc")' "--eval=(load \"$fixtures/fasl-package-read.cl\")"
# Package objects are resolved against live packages by primary name.
cp "$fixtures/fasl-package-object.cl" root/package-object.cl
"$image" --build-root="$root" '--eval=(compile-file "root/package-object.cl")'
mv root/package-object.cl root/package-object.source-removed
"$image" --build-root="$root" '--eval=(load "root/package-object.lpc")' "--eval=(load \"$fixtures/fasl-package-object-read.cl\")"
# Alter the first graph reference to an unknown existing-package name;
# even a valid seal must not create a new package by reference alone.
perl -MDigest::SHA=sha256_hex -e 'local $/; my $f=<>; my $p=substr($f,69); $p =~ s/\x11\x0bcommon-lisp/\x11\x0bfakepkg-xyz/ or die "package reference absent"; print "LPCF2",sha256_hex(unpack("H*",$p)),$p' root/package-object.lpc > root/bad-package-object.lpc
"$image" --build-root="$root" '--eval=(assert (handler-case (progn (load "root/bad-package-object.lpc") nil) (file-error () t)))' '--eval=(assert (not (find-package "FAKEPKG-XYZ")))'
test "${2:-}" != --data-only || exit 0
cp "$fixtures/fasl-native.cl" root/native.cl
"$image" --build-root="$root" '--eval=(compile-file "root/native.cl" :output-file "root/native.lpc")'
test -s root/native.lpc
mv root/native.cl root/native.source-removed
"$image" --build-root="$root" '--eval=(load "root/native.lpc")' '--eval=(assert (compiled-function-p (symbol-function (quote persistent-add))))' '--eval=(assert (= (persistent-add 35) 42))' '--eval=(assert (equal (persistent-choose nil) "no"))'
printf '%s\n' 'Native FASL persistence passed'
