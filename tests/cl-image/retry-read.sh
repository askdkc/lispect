#!/bin/sh
# A nested retry retains the completed prefix and the live file position.
set -eu
image=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-retry-read.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
printf '(incf *n*)\n(answer)\n' > forms.cl
printf '(defun answer () (error "first child"))\n' > patch.cl
printf '(defparameter *n* 0) (princ "opened")\n' > setup.cl
cp forms.cl original
run_reader() {
    "$image" --retry-source=forms.cl --retry-load=setup.cl \
        --retry-read=forms.cl --retry-offset=10 --retry-read-load=patch.cl \
        '--eval=(with-open-file (f "forms.cl") (eval (read-preserving-whitespace f)) (princ "read-once") (assert (= 42 (eval (read-preserving-whitespace f)))) (assert (= *n* 1)))'
}
(
    for i in $(seq 1 200); do
        if grep -q 'Attempt failed' err 2>/dev/null; then
            grep -q 'first child' err
            printf '(defun answer () 42)\n' > patch.cl
            printf '\n'
            exit
        fi
        sleep 0.1
    done
    exit 1
) | run_reader >out 2>err
test "$(grep -c 'Retry point before' err)" = 2
grep -q 'forms.cl at byte 10' err
test "$(grep -o 'read-once' out | wc -l)" -eq 1
test "$(grep -o 'opened' out | wc -l)" -eq 1
cmp forms.cl original
if "$image" --retry-read=forms.cl --retry-offset=10 --eval='(values)' >/dev/null 2>err; then exit 1; fi
grep -q 'retry-read-load' err
