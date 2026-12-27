#!/bin/sh
set -eu
image=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
root=$(pwd -P)
printf '%s\n' '(defparameter *n* 0)' > prefix.cl
printf '%s\n' '(incf *n*)' > first.cl
printf '%s\n' '(incf *n*) (load "nested.cl")' > last.cl
printf '%s\n' '(error "broken dependency")' > nested.cl
"$image" --build-root="$root" '--eval=(compile-file "first.cl")' >/dev/null
run_loads() {
    "$image" --sbcl-source-host --trace --build-root="$root" --retry-loads-from=first.lpc \
        '--eval=(load "prefix.cl")' '--eval=(load "first.lpc")' \
        '--eval=(load "last.cl")' '--eval=*n*'
}
(
    for i in $(seq 1 200); do
        if grep -q 'Attempt failed' events 2>/dev/null; then
            echo '(incf *n*)' > nested.cl
            printf '\n'
            exit
        fi
        sleep 0.1
    done
) | run_loads >actual 2>events
printf 'T\nT\nT\n3\n' | cmp - actual
test "$(grep -c '^Advanced checkpoint before' events)" = 2
test "$(grep -c '^FASL .*first.lpc$' events)" = 1
test "$(grep -c '^LOAD .*last.cl$' events)" = 2
grep -Eq '^LOAD-STATS gc-ns=[0-9]+ links=[0-9]+ emits=[0-9]+ units=[0-9]+ sites=[0-9]+ .*first.lpc$' events
echo '(error "cancel")' > nested.cl
if run_loads </dev/null >out 2>errors; then exit 1; fi
grep -q 'retry cancelled' errors
# Keep the decoded FASL and its first component. A repaired definition
# must be visible to the failed component without reloading the prefix.
printf '%s\n' '(incf *n*)' '(unless (ready) (error "not ready"))' > batch.lisp
printf '%s\n' '(defun ready () t)' > repair.cl
"$image" --build-root="$root" '--eval=(compile-file "batch.lisp")' >/dev/null
printf '\n' | "$image" --trace --build-root="$root" --retry-loads-from=batch.lpc \
    --retry-advance=repair.cl --retry-each-form '--eval=(defvar *n* 0)' \
    '--eval=(defun ready () nil)' '--eval=(load "batch.lpc")' '--eval=*n*' >batch.out 2>batch.err
test "$(tail -1 batch.out)" = 1
test "$(grep -c '^FASL .*batch.lpc$' batch.err)" = 1
test "$(grep -c '^LOAD .*repair.cl$' batch.err)" = 1
grep -q 'batch.lpc component 1' batch.err
grep -q 'not ready' batch.err
if "$image" --retry-loads-from=prefix.cl --retry-each-form '--eval=1' 2>errors; then exit 1; fi
grep -q 'needs --retry-advance' errors
