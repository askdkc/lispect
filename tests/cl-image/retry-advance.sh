#!/bin/sh
set -eu
image=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-retry-advance.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cd "$work"
printf '%s\n' '(incf *n*)' > first.cl
printf '%s\n' '(incf *n*)' > middle.cl
printf '%s\n' '(incf *n*)' > third.cl
printf '%s\n' '(progn (incf *n*) (unless (= (answer) 42) (error "answer missing")) *n*)' > last.cl
printf '%s\n' '(defvar *n* 0) (defun answer () 0)' > setup.cl
printf '%s\n' '(defun answer () 42)' > late.cl
start() {
    "$image" --trace --retry-read=first.cl --retry-read-load=setup.cl --retry-advance=late.cl \
       '--eval=(defun process-input (file) (with-open-file (f file) (eval (read-preserving-whitespace f))))' \
       '--eval=(process-input "first.cl")' '--eval=(process-input "middle.cl")' \
       '--eval=(process-input "third.cl")' '--eval=(process-input "last.cl")'
}
printf '\n' | start >actual 2>events
printf 'PROCESS-INPUT\n1\n2\n3\n4\n' | cmp - actual
test "$(grep -c 'Advanced checkpoint before' events)" -eq 3
test "$(grep -c 'Attempt failed' events)" -eq 1
test "$(grep -c '^LOAD .*late.cl$' events)" -eq 1
grep -q 'answer missing' events
if start </dev/null >cancel.out 2>cancel.err; then exit 1; fi
grep -q 'retry cancelled' cancel.err
echo 'Advancing retry: 3 boundaries, preserved prefix, rollback, success and EOF passed'
# Two forms in one stream, no timer delay. The retry retains the first form.
printf '(incf *n*)\n(progn (incf *n*) (assert (= (answer) 42)) *n*)\n' > pair.cl
printf '\n' | "$image" --retry-read=pair.cl --retry-read-load=setup.cl \
    --retry-advance=late.cl --retry-each-form \
    '--eval=(with-open-file (f "pair.cl") (eval (read-preserving-whitespace f)) (eval (read-preserving-whitespace f)))' >pair.out 2>pair.err
printf '2\n' | cmp - pair.out
test "$(grep -c '^Advanced checkpoint before' pair.err)" = 1
test "$(grep -c 'Attempt failed' pair.err)" = 1
