#!/bin/sh
# $1 checkpoint root, $2 generated order, $3 Lispect, $4 macro names,
# optionally followed by host source paths to limit the inspection.
set -eu
test "$#" -ge 4
export LC_ALL=C
tree=$1 order=$2 lispect=$3
shift 3
gen=$(mktemp "${TMPDIR:-/tmp}/lispect-sites.XXXXXXXX")
trap 'rm -f "$gen"' EXIT
awk '/^\(defun /{keep=($2 ~ /^(read-all|read-one|read-at|string-end|read-string|read-el-code|read-el-vector|read-many|fail|delimiter|unescape|skip|scan|move|iv-num|repl-contains|cat4|cat3|pos|begins|require|one|two|get|put|peek|progn0|add|missing|found|lookup|lookup-before|each|head|group\?|repl-text|repl-source|repl-escape|dt-min)$/)} keep' compiler/lispect.lisp > "$gen"
awk '/^\(defun /{keep=($2 ~ /^(ci-ok|ci-error|ci-exit|ci-nil|ci-has|ci-type-error|ca-alphabet|ca-byte|sf-hex-byte|sf-hex-octets|fp-varint-at|fo-kinds|fo-continuation\?|fo-edge-record\?|fo-edge-start|fo-valid-edges\?|fo-package-name\?|fo-utf8-width|fo-utf8\?|fo-read-record-with-kinds|fo-read-u32|fo-read-blob|fo-read-text|fo-hash|fo-unseal|fo-read-file-payload|fo-read-graph|fo-object-limit)$/)}keep' compiler/cl-state.lisp compiler/cl-data.lisp compiler/sbcl/streams.lisp compiler/sbcl/fasl.lisp compiler/sbcl/fasl-objects.lisp >> "$gen"
cat compiler/sbcl/arm64-call-sites.lisp >> "$gen"
"$lispect" run "$gen" "$tree" "$order" "$@"
