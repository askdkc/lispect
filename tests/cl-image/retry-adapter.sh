#!/bin/sh
set -eu
image=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-retry-adapter.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
root=$(pwd -P)
echo '(assert (= (answer) 42)) (assert (= *n* 1)) (princ "loaded")' > source.lisp
echo '(incf *n*) (defun answer () 41)' > adapter.lisp
cp source.lisp original
(
    for i in $(seq 1 150); do
        if grep -q 'Attempt failed' err 2>/dev/null; then
            echo '(incf *n*) (defun answer () 42)' > adapter.lisp
            printf '\n'
            exit
        fi
        sleep 0.1
    done
    exit 1
) | "$image" --build-root="$root" --retry-source=source.lisp --retry-load=adapter.lisp \
    '--eval=(progn (defparameter *n* 0) (princ "prefix"))' '--eval=(load "source.lisp")' >out 2>err
cmp source.lisp original
test "$(grep -c 'Retry point before' err)" = 1
test "$(grep -c 'Attempt failed' err)" = 1
test "$(grep -c prefix out)" = 1
test "$(grep -c loaded out)" = 1
if "$image" --retry-load=adapter.lisp '--eval=42' >/dev/null 2>err; then exit 1; fi
grep -q 'requires a different --retry-source' err
