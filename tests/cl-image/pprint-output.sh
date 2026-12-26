#!/bin/sh
set -eu
image=$1
src=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
for name in flat nested list list-extra level column format format-extra circle logical-circle circle-dynamic circle-level fill-linear tabs tabs-nested format-tabs lines dispatch entry write symbol-quote special format-write format-logical format-logical-list format-justification format-case format-plural format-conditional format-iteration format-up-up format-indirect format-function format-cursor; do
  "$image" "$src/pprint-$name.cl" >"$work/$name.out"
  cmp "$src/pprint-$name.expected" "$work/$name.out"
done
"$image" --require-true "$src/pprint-report.cl"
cp "$src/pprint-persistence.cl" "$work/pprint-source.cl"
(
  cd "$work"
  "$image" --build-root="$work" '--eval=(compile-file "pprint-source.cl" :output-file "pprint-source.lpc")'
  test -s pprint-source.lpc
  mv pprint-source.cl pprint-source.removed
  "$image" --build-root="$work" '--eval=(load "pprint-source.lpc")' '--eval=(assert (string= (persistent-pretty-list (quote (aaa bbb ccc))) (format nil "pre (AAA~%     BBB~%     CCC)")))'
)
if "$image" --step-limit=100000 "$src/pprint-circle-guard.cl" >"$work/circle-guard.out" 2>&1; then
  echo 'unbounded ordinary deferred circular print unexpectedly succeeds' >&2; exit 1
fi
grep -q 'unbounded ordinary print of deferred logical circle' "$work/circle-guard.out"
"$image" --require-true "$src/pprint-tab-bounds.cl"

"$image" --require-true "$src/pprint-format-tab-bounds.cl"

"$image" --require-true "$src/pprint-dispatch-errors.cl"

"$image" --require-true "$src/pprint-write-errors.cl"

if "$image" --step-limit=100000 "$src/pprint-format-logical-list-guard.cl" >"$work/format-logical-list-guard.out" 2>&1; then
  echo 'unbounded circular FORMAT unexpectedly succeeds' >&2; exit 1
fi
grep -q 'unbounded circular FORMAT logical block' "$work/format-logical-list-guard.out"
