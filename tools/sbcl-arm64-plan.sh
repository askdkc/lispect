#!/bin/zsh -f
# Reuse the two independent stages of the Darwin dependency plan. Never
# run make-config, rebuild the compiler, or treat a plan as a LOAD receipt.
set -eu
script=$0
out=$1 tree=$2 image=$3 lispect=$4 host=$5 source=$6
shift 6
test -x "$image"
test -x "$lispect"
stems="$out/arm64-stems.lisp-expr"
order="$out/arm64-order.tsv"
cold="$tree/src/cold"

# Compare file identities and ordered paths. Use nanosecond modification
# time tests for rapid edits, plus inode and change times for replacement
# or restoration of an older file with its original timestamp.
zmodload zsh/stat
identity() {
    local file
    local -a changes inodes
    zstat -A changes +ctime "$@"
    zstat -A inodes +inode "$@"
    REPLY="$PWD ${(j: :)changes} ${(j: :)inodes}"$'\n'"${(F)@}"
    stale=no
    for file in "$@"; do
        if [[ $file -nt $stamp ]]; then stale=yes; break; fi
    done
}
stem_inputs() {
    identity "$script" "$image" compiler/sbcl/arm64-order.cl "$tree/loader.lisp" \
        "$cold/shared.lisp" "$cold/shebang.lisp" "$cold/build-order.lisp-expr" \
        "$cold/base-target-features.lisp-expr" "$tree/local-target-features.lisp-expr"
}
plan_inputs() {
    if test -n "$host"; then set -- "$host" "$@"; fi
    identity "$script" "$lispect" "$source" "$stems" compiler/sbcl/convert.lisp \
        compiler/sbcl/arm64-plan.lisp compiler/sbcl/ports.lisp-expr compiler/sbcl/generated.lisp "$@"
}
hit() {
    local -a output
    [[ $stale = no && -s $1 && -f $1.inputs ]] || return 1
    zstat -A output -F '%s.%N' +ctime "$1" || return 1
    [[ "$output"$'\n'"$REPLY" == "$(<"$1.inputs")" ]]
}
publish() {
    local -a output
    mv "$1" "$2"
    zstat -A output -F '%s.%N' +ctime "$2"
    printf '%s\n%s\n' "$output" "$REPLY" > "$work/key"
    mv "$work/key" "$2.inputs"
}
stamp=$stems
stem_inputs
before=$REPLY
if hit "$stems"; then
    stamp=$order
    plan_inputs "$@"
    if hit "$order"; then exit 0; fi
    reuse=yes
else
    reuse=no
fi
mkdir -p "$out"
work=$(mktemp -d "$out/order.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
if test "$reuse" = no; then
    stamp=$work/start
    : > "$stamp"
    forms=$(cat compiler/sbcl/arm64-order.cl)
    (cd "$tree" && "$image" --build-root="$(pwd -P)" \
        '--eval=(load "loader.lisp")' '--eval=(load "src/cold/shared.lisp")' \
        '--eval=(in-package "SB-COLD")' --eval="$forms") > "$work/raw"
    awk '/^\(stem /' "$work/raw" > "$work/order"
    test -s "$work/order"
    stem_inputs
    [[ $stale = no && "$before" == "$REPLY" ]] || { echo "order input changed during extraction" >&2; exit 1; }
    publish "$work/order" "$stems"
    stamp=$order
    plan_inputs "$@"
fi
inputs=$REPLY
stamp=$work/start
: > "$stamp"
printf '%s\n' "$@" > "$work/working"
if test -n "$host"; then
    cp "$host" "$work/host"
else
    git show e760595:Makefile > "$work/saved"
    awk '/^CL_IMAGE = /{live=1}/^CL_DRIVER =/{live=0}live{for(i=1;i<=NF;i++)if($i~/[.]lisp$/) print $i}' "$work/saved" > "$work/host"
fi
awk '/^\(defun /{keep=($2 ~ /^(read-all|read-one|read-at|string-end|read-string|read-el-code|read-el-vector|read-many|fail|delimiter|unescape|skip|scan|move|iv-num|cat3|pos|begins|require|one|two|get|put|peek|progn0|add|missing|found|lookup|lookup-before|each|head|group\?|repl-text|repl-source|repl-escape|name-index|named-lookup|name-bucket|split-lines|demand|reject)$/)} keep' "$source" > "$work/plan.lisp"
awk '/^\(defun /{keep=($2=="sc-units")} keep' compiler/sbcl/convert.lisp >> "$work/plan.lisp"
cat compiler/sbcl/arm64-plan.lisp >> "$work/plan.lisp"
"$lispect" run "$work/plan.lisp" "$stems" "$work/working" "$work/host" > "$work/plan.tsv"
plan_inputs "$@"
[[ $stale = no && "$inputs" == "$REPLY" ]] || { echo "plan input changed during analysis" >&2; exit 1; }
publish "$work/plan.tsv" "$order"
