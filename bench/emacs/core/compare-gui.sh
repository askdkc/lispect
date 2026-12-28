#!/bin/sh
# Run with CORE_WORK pointing at signed apps. Each invocation exits its own GUI.
set -eu
work=${CORE_WORK:?set CORE_WORK to an absolute path}
ref=${CORE_REFERENCE:-Previous}
unset LP_DAILY_LONG_PHP LP_DAILY_WHOLE_STEP
for n in 1 2 3 4; do
  case $n in
    1|4) order="$ref Lispect" ;;
    *) order="Lispect $ref" ;;
  esac
  case $n in
    2|4) export LP_DAILY_REVERSE=1 ;;
    *) unset LP_DAILY_REVERSE ;;
  esac
  unset LP_DAILY_FOCUS
  for app in $order; do
    exe="$work/$app.app/Contents/MacOS/Emacs"
    export LP_DAILY_OUT="$work/$app.$n.daily.tsv"
    "$exe" -Q --no-splash -l "$PWD/bench/emacs/core/daily.el"
    export LP_CORE_RESULT="$work/$app.$n.gui.tsv"
    "$exe" -Q --no-splash -l "$PWD/bench/emacs/core/gui.el"
  done
done
for app in "$ref" Lispect; do
  export LP_CLIENT_RESULT="$work/$app.client"
  "$work/$app.app/Contents/MacOS/Emacs" -Q -l "$PWD/bench/emacs/core/client-check.el"
  export LP_GEOMETRY="$work/$app.geometry"
  "$work/$app.app/Contents/MacOS/Emacs" -Q -l "$PWD/bench/emacs/core/redraw-check.el"
done
cmp "$work/$ref.geometry" "$work/Lispect.geometry"
export LP_DAILY_LONG_PHP=1
for scope in long whole; do
  if [ "$scope" = whole ]; then export LP_DAILY_WHOLE_STEP=1; fi
  for pair in "$ref.1" Lispect.1 Lispect.2 "$ref.2" "$ref.3" Lispect.3 Lispect.4 "$ref.4"; do
    export LP_DAILY_OUT="$work/$pair.$scope"
    "$work/${pair%.*}.app/Contents/MacOS/Emacs" -Q --no-splash -l "$PWD/bench/emacs/core/daily.el"
  done
done
