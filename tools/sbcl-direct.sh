#!/bin/sh
# Prepare and run one direct source group in a private ARM64 checkpoint copy.
# All SBCL parsing, selection and conversion live in the Lispect sources.
set -eu
tree=$(cd "$1" && pwd -P)
image=$2
lispect=$3
prefix=$4
last=$5
mode=${6:-load}
recheck=${7:-0}
case "$recheck" in *[!0-9]*) exit 2;; esac
case "$mode" in load|compile) ;; *) exit 2;; esac
test -x "$image"
test -x "$lispect"
gen=$(mktemp "${TMPDIR:-/tmp}/lispect-direct.XXXXXXXX")
trap 'rm -f "$gen" "$gen.out"' EXIT
awk '/^\(defun /{keep=($2 ~ /^(read-one|read-at|string-end|read-string|read-el-code|read-el-vector|read-many|read-all|skip|peek|delimiter|unescape|fail|scan|move|iv-num|cat3|pos|begins|require|one|two|get|put|progn0|add|missing|found|lookup|lookup-before|each|head|group\?|repl-escape|repl-text|repl-source|dialect-upper)$/)} keep' compiler/lispect.lisp > "$gen"
awk '/^\(defun /{keep=($2=="cc-find" || $2=="sc-source-defun")}keep' compiler/emacs-core.lisp compiler/sbcl/convert.lisp >> "$gen"
if test "$prefix" = tls-plan; then
    cat compiler/sbcl/arm64-tls-plan.lisp >> "$gen"
    "$lispect" run "$gen" "$tree" "$last"
    exit 0
fi
cat compiler/sbcl/direct-forms.lisp >> "$gen"
if test "$prefix" = forms; then
    "$lispect" run "$gen" "$tree" - "$last"
    exit 0
fi
if test "$prefix" = environment; then
    "$lispect" run "$gen" "$tree" compiler/sbcl/direct-environment-prefix.cl compiler/sbcl/arm64-environment.lisp-expr --environment-image
    exit 0
fi
if test "$prefix" = numeric; then
    "$lispect" run "$gen" "$tree" compiler/sbcl/direct-number-prefix.cl compiler/sbcl/arm64-number.lisp-expr --number-image
    exit 0
fi
if test "$prefix" = calendar; then
    "$lispect" run "$gen" "$tree" compiler/sbcl/direct-time-prefix.cl compiler/sbcl/arm64-time.lisp-expr --time-image
    exit 0
fi
if test "$prefix" = printer; then
    "$lispect" run "$gen" "$tree" compiler/sbcl/direct-print-prefix.cl compiler/sbcl/arm64-print.lisp-expr --image
    exit 0
fi
test -d "$tree/obj/from-host"
test -e "$tree/local-target-features.lisp-expr"
out="$tree/obj/lispect"
mkdir -p "$out" "$out/host/src/compiler/arm64" "$out/host/src/compiler/generic" "$out/host/src/code" "$out/host/src/pcl" "$out/host/src/assembly/arm64"
"$lispect" run "$gen" "$tree" compiler/sbcl/direct-print-prefix.cl compiler/sbcl/arm64-print.lisp-expr > "$gen.out"
mv "$gen.out" "$out/print.cl"
"$lispect" run "$gen" "$tree" - compiler/sbcl/arm64-print-users.lisp-expr > "$gen.out"
mv "$gen.out" "$out/print-users.cl"
"$lispect" run "$gen" "$tree" - "${SBCL_ARM64_REFRESH:-compiler/sbcl/arm64-checkpoint-refresh.lisp-expr}" > "$gen.out"
"$lispect" run "$gen" "$tree" - compiler/sbcl/arm64-prereqs.lisp-expr >> "$gen.out"
"$lispect" run "$gen" "$tree" compiler/sbcl/direct-cache-prefix.cl compiler/sbcl/arm64-caches.lisp-expr >> "$gen.out"
mv "$gen.out" "$out/refresh.cl"
"$lispect" run "$gen" "$tree" - compiler/sbcl/arm64-inherited.lisp-expr > "$gen.out"
mv "$gen.out" "$out/inherited.cl"
"$lispect" run "$gen" "$tree" compiler/sbcl/direct-sequence-prefix.cl compiler/sbcl/arm64-sequence.lisp-expr > "$gen.out"
mv "$gen.out" "$out/sequence.cl"
"$lispect" run "$gen" "$tree" - compiler/sbcl/arm64-loop-prereqs.lisp-expr > "$gen.out"
mv "$gen.out" "$out/copy-list-to.lisp"
"$lispect" run "$gen" "$tree" - compiler/sbcl/arm64-conditions.lisp-expr > "$gen.out"
mv "$gen.out" "$out/host-conditions.cl"
"$lispect" run "$gen" "$tree" compiler/sbcl/direct-reader-prefix.cl compiler/sbcl/arm64-compat.lisp-expr > "$gen.out"
cat compiler/sbcl/direct-reader-install.cl >> "$gen.out"
mv "$gen.out" "$out/reader.cl"
if test "${SBCL_ARM64_SESSION:-0}" = 1; then
    "$lispect" run "$gen" "$tree" - compiler/sbcl/arm64-genesis-tls.lisp-expr > "$gen.out"
    mv "$gen.out" "$out/tls-host.cl"
    "$lispect" run "$gen" "$tree" - compiler/sbcl/arm64-core-reader.lisp-expr > "$gen.out"
    mv "$gen.out" "$out/core-reader.cl"
    "$lispect" run "$gen" "$tree" - compiler/sbcl/arm64-arena.lisp-expr > "$gen.out"
    mv "$gen.out" "$out/new-arena.cl"
fi
cp compiler/sbcl/arm64-direct.cl compiler/sbcl/arm64-adapter.cl compiler/sbcl/arm64-target-adapter.cl compiler/sbcl/arm64-literal-types.cl compiler/sbcl/arm64-host-macros.cl compiler/sbcl/arm64-ir1-inline.cl compiler/sbcl/arm64-host-loop.cl compiler/sbcl/arm64-host-sequences.cl compiler/sbcl/arm64-reader-tail.cl compiler/sbcl/arm64-translators.cl compiler/sbcl/arm64-host-handlers.cl compiler/sbcl/arm64-blocks.cl "$out/"
cp compiler/sbcl/arm64-workers.cl compiler/sbcl/arm64-worker-replay.cl compiler/sbcl/arm64-host-format.cl compiler/sbcl/arm64-recursive-fold.cl compiler/sbcl/arm64-keyword-cycle.cl "$out/"
# Share source recovery and native recompilation with partial Genesis hosts.
sed '/^(lispect-inline-edges /,$d' compiler/sbcl/arm64-ir1-inline.cl > "$out/arm64-host-functions.cl"
if ! test -e "$out/arm64-read-adapter.cl"; then
    cp compiler/sbcl/arm64-read-adapter.cl "$out/"
fi
if test "$prefix" = prepare; then exit 0; fi
case "$prefix" in ''|*[!0-9]*) exit 2;; esac
case "$last" in ''|*[!0-9]*) exit 2;; esac
group=$(cat compiler/sbcl/arm64-group.cl)
rm -f "$gen" "$gen.out"
trap - EXIT
cd "$tree"
case "${SBCL_ARM64_SOURCE_HOST:-0}" in
    0) set -- ;;
    1) set -- --sbcl-source-host ;;
    *) echo "expected SBCL_ARM64_SOURCE_HOST=0 or 1" >&2; exit 2 ;;
esac
if test "${SBCL_ARM64_SESSION:-0}" = 1; then
    test -z "${SBCL_ARM64_RETRY_LOADS_FROM:-}" || { echo "choose session or rolling LOAD retry" >&2; exit 2; }
    set -- "$@" --work-session
elif test -n "${SBCL_ARM64_RETRY_LOADS_FROM:-}"; then
    test "$mode" = load || { echo "rolling LOAD retry requires load mode" >&2; exit 2; }
    set -- "$@" "--retry-loads-from=$SBCL_ARM64_RETRY_LOADS_FROM"
    if test -n "${SBCL_ARM64_RETRY_ADAPTER:-}"; then
        set -- "$@" "--retry-advance=$SBCL_ARM64_RETRY_ADAPTER"
    fi
else
    set -- "$@" --retry-source=obj/lispect/arm64-direct.cl
fi
exec "$image" "$@" --trace --build-root="$tree" --step-limit=1000000000 \
  '--eval=(load "loader.lisp")' \
  '--eval=(load "src/cold/shared.lisp")' \
  '--eval=(in-package "SB-COLD")' \
  '--eval=(setf *host-obj-prefix* "obj/from-host/" *target-obj-prefix* "obj/from-xc/")' \
  '--eval=(load "src/cold/set-up-cold-packages.lisp")' \
  '--eval=(load "src/cold/defun-load-or-cload-xcompiler.lisp")' \
  "--eval=(defparameter *direct-prefix* $prefix)" \
  "--eval=(defparameter *direct-end* $last)" \
  "--eval=(defparameter *direct-mode* :$mode)" \
  "--eval=(defparameter *direct-recheck* $recheck)" \
  '--eval=(defvar *direct-group*)' --eval="$group"
