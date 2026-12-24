#!/bin/sh
set -eu
image=$1
fixture="$(pwd -P)/tests/cl-image/ucd-output-pages.cl"
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-ucd-pages.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp "$fixture" "$work/test.cl"
cd "$work"
"$image" --build-root="$(pwd -P)" --require-true test.cl
# Exact outputs from the pinned SBCL OUTPUT-UCD-DATA, bounded to 3 pages.
printf '%s  %s\n' \
  5134862baece1b7595223bfbbf9cbdc71af9b97139a55c114872bf21bd58c4d3 ucdhigh.dat \
  00d02b09b2ac157a61ca8c75706abb9448582f8b120f6659465d2dacc3ea7709 ucdlow.dat | shasum -a 256 -c -
