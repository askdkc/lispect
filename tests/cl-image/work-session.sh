#!/bin/sh
set -eu
image=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
printf '%s\n' '(defvar *n* 0) (princ "prefix")' > prefix.cl
# Send the whole batch in a pipe. A worker must not lose buffered requests.
printf '%s\n' '(incf *n*)' '(progn (incf *n*) (error "undo"))' \
    '(progn (lispect:gc :full) (incf *n*))' '(defun answer () *n*)' \
    '(answer)' ':quit' | "$image" --work-session prefix.cl >out 2>events
printf 'prefix1\n2\nANSWER\n2\n' | cmp - out
test "$(grep -c '^SESSION-COMMIT$' events)" = 4
test "$(grep -c '^SESSION-ROLLBACK$' events)" = 1
grep -q 'undo' events
if printf '(error "last")\n' | "$image" --work-session >out 2>events; then exit 1; fi
grep -q 'session ended after failed request' events
if "$image" --work-session --stdin </dev/null >out 2>events; then exit 1; fi
grep -q 'dedicated stdin' events
if "$image" --work-session --retry-loads-from=prefix.cl </dev/null >out 2>events; then exit 1; fi
grep -q 'dedicated stdin' events
