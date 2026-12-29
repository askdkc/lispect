#!/bin/sh
# Exercise the original Darwin Genesis word and BIGVEC routines. The
# source group uses the portable host branch and the 64-bit target.
set -eu
tree=$1
image=$2
lispect=$3
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-genesis.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
for part in host header packages package-ids reader vm bigvec space hash dsd slots wired; do
  sh tools/sbcl-direct.sh "$tree" "$image" "$lispect" forms \
     "compiler/sbcl/arm64-genesis-$part.lisp-expr" > "$work/$part.cl"
done
cp tests/cl-image/rename-and-delete.cl "$work/replace.cl"
cp tests/cl-image/genesis-bigvec.cl "$work/check.cl"
cp tests/cl-image/genesis-intern.cl "$work/intern-check.cl"
awk '/^\(defun /{keep=($2 ~ /^(read-one|read-at|string-end|read-string|read-el-code|read-el-vector|read-many|skip|peek|delimiter|unescape|fail|scan|move|iv-num|cat3|pos|require|one|two|get|put|progn0|add|missing|found|lookup|lookup-before|each|head|group\?)$/)} keep' compiler/lispect.lisp > "$work/fields.lisp"
awk '/^\(defun /{keep=($2=="cc-find")}keep' compiler/emacs-core.lisp >> "$work/fields.lisp"
cat tests/sbcl-genesis-fields.lisp >> "$work/fields.lisp"
"$lispect" run "$work/fields.lisp" "$tree/src/code/package.lisp" > "$work/slots.sexp"
cp tests/cl-image/genesis-slots.cl "$work/slots-check.cl"
cp tests/cl-image/genesis-space.cl "$work/space-check.cl"
cp tests/cl-image/genesis-setup.cl "$work/setup.cl"
cp "$tree/version.lisp-expr" "$tree/src/code/string-hash.lisp" "$tree/tools-for-build/corefile.lisp" compiler/sbcl/arm64.tags "$work/"
(
  cd "$tree"
  "$image" --sbcl-source-host '--eval=(load "loader.lisp")' '--eval=(load "src/cold/shared.lisp")' \
      '--eval=(let ((*print-level* nil) (*print-length* nil) (*print-pretty* nil)) (format t "~&TARGET ~S~%" sb-xc:*features*))'
) > "$work/features.log"
sed -n 's/^TARGET //p' "$work/features.log" > "$work/features.sexp"
test -s "$work/features.sexp"
mkdir "$work/output"
if test -f "$tree/output/dynamic-space-size.txt"; then
  cp "$tree/output/dynamic-space-size.txt" "$work/output/"
fi
if test -n "${SBCL_ARM64_TARGET_OBJECT:-}"; then
  cp "$SBCL_ARM64_TARGET_OBJECT" "$work/target.fasl"
fi
cd "$work"
run_genesis_group() {
  "$image" --build-root="$(pwd -P)" '--eval=(load "setup.cl")' '--eval=(set-dispatch-macro-character #\# #\+ (function sb-cold::read-targ-feature-expr))' '--eval=(set-dispatch-macro-character #\# #\- (function sb-cold::read-targ-feature-expr))' "$@"
}
if test "${SBCL_ARM64_SESSION:-0}" = 1; then
  printf 'Genesis work directory %s\n' "$(pwd -P)"
  run_genesis_group --work-session '--eval=(load "bigvec.cl")' '--eval=(load "space.cl")' '--eval=(load "slots.cl")'
  exit 0
fi
run_genesis_group '--eval=(assert (load "replace.cl"))' '--eval=(compile-file "bigvec.cl")'
test -s bigvec.lpc
run_genesis_group '--eval=(load "bigvec.lpc")' '--eval=(compile-file "space.cl")' '--eval=(compile-file "slots.cl")'
test -s space.lpc && test -s slots.lpc
run_genesis_group '--eval=(load "bigvec.lpc")' '--eval=(load "space.lpc")' '--eval=(load "slots.lpc")' \
    '--eval=(assert (load "slots-check.cl"))' '--eval=(assert (load "intern-check.cl"))' \
    '--eval=(assert (load "check.cl"))' '--eval=(assert (load "space-check.cl"))'
test "$(wc -c <bigvec.data)" -eq 65539
test "$(od -An -tx1 words.bin | tr -d ' \n')" = 08070605040302011032547698badcfeffffffffffffffff2a00000000000000
echo 'Genesis BIGVEC, word access and GSPACE passed in a fresh image'
