#!/bin/sh
# Dedicated Cocoa builds. Oracle.app must be built with bidi-oracle.py.
set -eu
work=${CORE_WORK:?set CORE_WORK to an absolute path}
for app in Previous Lispect Standard Oracle; do
  exe="$work/$app.app/Contents/MacOS/Emacs"
  export LP_GEOMETRY="$work/$app.expanded"
  "$exe" -Q --no-splash -l "$PWD/bench/emacs/core/redraw-check.el" 2>"$work/$app.check.log"
  test "$(wc -l < "$LP_GEOMETRY")" -eq 960
  cmp "$work/Previous.expanded" "$LP_GEOMETRY"
done
grep 'bidi checked' "$work/Oracle.check.log" | tail -1
grep -q 'bidi checked 1$' "$work/Oracle.check.log"
for app in Previous Lispect; do
  export LP_PHASES="$work/$app.phases"
  "$work/$app.app/Contents/MacOS/Emacs" -Q --no-splash -l "$PWD/bench/emacs/core/redisplay-phases.el"
done
python3 bench/emacs/core/bidi-phases.py "$work"
