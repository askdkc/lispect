#!/bin/sh
# Build two images in a fresh directory, leaving the checkout untouched.
set -eu
rev=92a891b885ca4984fe85a297f5a67515f8c15eb3
work=$(mktemp -d)
echo "Building in $work" >&2
git archive "$rev" -o "$work/source.tar"
tar -xf "$work/source.tar" -C "$work"
mkdir -p "$work/target/arm64"
cp "${LISPECT:-target/arm64/lispect}" "$work/target/arm64/"
cd "$work"
make -o target/arm64/lispect cl-image >&2
out=target/arm64
# Force both period lookups to fail. Skip the generic zero shortcut
# and remove only the zero guard from the four-chain product emitter.
sed -e 's/(up-period expr)/0/' -e 's/(up-period idx)/0/' \
    -e 's/(up-shortcut f term)/(progn0)/' \
    -e '/^(defun up-product-words/,/^(defun up-product-offset/ {
      /s64-alu "subs" true 31 1 12/d
      /fu64-csel [12] [12] 31 11/d
    }' "$out/cl-image.lisp" > "$out/full.lisp"
test "$(diff "$out/cl-image.lisp" "$out/full.lisp" | grep -c '^< ')" -eq 6
mkdir full
"$out/cl-driver" build full "$out/full.lisp" >&2
codesign --verify --strict full/first
echo "$work"
