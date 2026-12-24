#!/bin/sh
set -eu
image=$1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
cat > "$tmp/loop.cl" <<'CL'
(let ((total 0))
  (dotimes (i 2000)
    (incf total i))
  (assert (= total 1999000)))
t
CL
if "$image" --step-limit=10 "$tmp/loop.cl" >"$tmp/low" 2>&1; then
  echo 'low budget unexpectedly succeeds' >&2; exit 1
fi
grep -q 'evaluation step limit' "$tmp/low"
"$image" --step-limit=1000000 --require-true "$tmp/loop.cl"
"$image" --require-true "$tmp/loop.cl"
for value in 0 -1 abc 9223372036854775808
do
  if "$image" "--step-limit=$value" "$tmp/loop.cl" >"$tmp/invalid" 2>&1; then
    echo "invalid budget accepted: $value" >&2; exit 1
  fi
done
