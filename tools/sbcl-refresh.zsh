#!/bin/zsh -f
# Cache the fixed full host scan. Direct call-site probes always run.
set -eu
# UTC avoids a local timezone lookup per nanosecond timestamp.
export LC_ALL=C TZ=UTC0
zmodload zsh/stat
out=$1 tree=$2 lispect=$3
order=$out/arm64-stems.lisp-expr
result=$out/arm64-checkpoint-refresh.lisp-expr
scanner=tools/sbcl-call-sites.sh
inputs=("$0" "$scanner" "$lispect" "$order" compiler/lispect.lisp
        compiler/cl-{state,data}.lisp compiler/sbcl/{streams,fasl,fasl-objects,arm64-call-sites}.lisp)
snapshot() {
    local -a times ids
    zstat -A times -F '%s.%N' +ctime "$@"
    zstat -A ids +inode "$@"
    REPLY="${(j: :)times} ${(j: :)ids}"
}
snapshot "${inputs[@]}"
base="$PWD $tree $REPLY"$'\n'"${(F)inputs}"
# The reader determines the exact dependencies, including objects that
# currently contain no matches. Never skip a missing or changed object.
if [[ -f $result && -s $result.objects && -f $result.inputs ]]; then
    saved=$(<"$result.inputs")
    if [[ $saved = "$base"$'\n'* ]]; then
        objects=("${(@f)$(<"$result.objects")}")
        snapshot "$result" "$result.objects"
        if [[ $saved = "$base"$'\n'"$REPLY"$'\n'* ]]; then
            key="$base"$'\n'"$REPLY"
            snapshot "${objects[@]}"
            if [[ $saved = "$key"$'\n'"$REPLY" ]]; then exit 0; fi
        fi
    fi
fi
work=$(mktemp -d "$out/refresh.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
sh "$scanner" "$tree" "$order" "$lispect" --list-host-objects > "$work/objects"
objects=("${(@f)$(<"$work/objects")}")
snapshot "${objects[@]}"
before=$REPLY
sh "$scanner" "$tree" "$order" "$lispect" pprint-logical-block > "$work/selection"
snapshot "${inputs[@]}"
[[ $base = "$PWD $tree $REPLY"$'\n'"${(F)inputs}" ]] || { echo 'scan inputs changed' >&2; exit 1; }
snapshot "${objects[@]}"
[[ $before = "$REPLY" ]] || { echo 'host objects changed' >&2; exit 1; }
mv "$work/selection" "$result"
mv "$work/objects" "$result.objects"
snapshot "$result" "$result.objects"
printf '%s\n%s\n%s\n' "$base" "$REPLY" "$before" > "$work/key"
mv "$work/key" "$result.inputs"
