#!/bin/sh
set -eu
image=$1
fixtures="$(pwd -P)/tests/cl-image"
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-restart-fasl.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
cp "$fixtures"/restart-fasl*.cl .
"$image" --build-root="$work" '--eval=(compile-file "restart-fasl-unit.cl")'
test -s restart-fasl-unit.lpc
mv restart-fasl-unit.cl source.removed
# Recreate the old integer mask record in place of the three option references.
perl -MDigest::SHA=sha256_hex -e '
  local $/;
  my $payload = substr(<>, 69);
  $payload =~ s/\x09\x0frestart-options\x03(?:[\x80-\xff]*[\x00-\x7f]){3}/\x03\x01\x37/
    or die "missing restart options";
  print "LPCF2", sha256_hex(unpack("H*", $payload)), $payload;
' restart-fasl-unit.lpc > old-options.lpc
"$image" --build-root="$work" \
  '--eval=(assert (handler-case (progn (load "old-options.lpc") nil) (file-error () t)))' \
  '--eval=(assert (not (fboundp (quote fasl-restart-plain))))'
"$image" --build-root="$work" '--eval=(load "restart-fasl-unit.lpc")' '--eval=(load "restart-fasl-read.cl")'
