#!/bin/sh
set -eu
driver=$1
ordinary=$2
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-private-depth.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/private"
cat > "$work/deep.lisp" <<'CL'
(defun deep ((n i64)) i64 (if (= n 0) 0 (+ 1 (deep (- n 1)))))
(print (decimal (deep (integer (arg 0)))))
CL
"$ordinary" build --arm64 "$work/deep.lisp" -o "$work/ordinary"
"$driver" build "$work/private" "$work/deep.lisp"
codesign --verify --strict "$work/private/first"
test "$("$work/ordinary" 1000)" = 1000
if "$work/ordinary" 1500 > "$work/old.log" 2>&1; then exit 1; fi
grep -q 'E_LIMIT: call depth exceeded' "$work/old.log"
test "$("$work/private/first" 1500)" = 1500
test "$("$work/private/first" 4000)" = 4000
if "$work/private/first" 4096 > "$work/new.log" 2>&1; then exit 1; fi
grep -q 'E_LIMIT: call depth exceeded' "$work/new.log"
printf '%s\n' 'Private CL depth guard passed'
