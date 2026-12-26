#!/bin/sh
# Run with the absolute path to lispect-cl.
set -eu
image=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
root=$(pwd -P)
echo '(defparameter *attempt* 0) (princ "loaded-once")' > host.lisp
"$image" --build-root="$root" '--eval=(compile-file "host.lisp")' >/dev/null
echo '(incf *attempt*) (error "first failure")' > show.lisp
retry() {
    "$image" --build-root="$root" --retry-source=show.lisp \
        '--eval=(load "host.lpc")' '--eval=(load "show.lisp")'
}
(
    for i in $(seq 1 100); do
        if grep -q 'Attempt failed' errors 2>/dev/null; then
            echo '(if (= *attempt* 0) (princ "restored") (error "dirty state"))' > show.lisp
            printf '\n'
            exit
        fi
        sleep 0.1
    done
) | retry >out 2>errors
grep -q 'first failure' errors
test "$(grep -c 'Retry point before' errors)" = 1
printf 'loaded-onceT\nrestoredT\n' | cmp - out
echo '(error "stop")' > show.lisp
if retry </dev/null >out 2>errors; then exit 1; fi
grep -q 'retry cancelled' errors
