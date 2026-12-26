#!/bin/sh
set -eu
image=$1
fixtures="$(pwd -P)/tests/cl-image"
work=$(mktemp -d "${TMPDIR:-/tmp}/lispect-build-root.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/physical/root" "$work/default/root" "$work/negative/root" "$work/negative/out"
(
    cd "$work/physical"
    "$image" --build-root="$(pwd -P)/root" --require-true "$fixtures/build-root.cl"
    printf '%s' 'actual SBCL host output' > expected.txt
    printf '\000\012\377\200\101' > expected.bin
    cmp expected.txt root/nested/renamed.txt
    cmp expected.bin root/nested/data.bin
    test ! -e root/nested/text.txt
    "$image" --require-true "$fixtures/build-root-read.cl"
    TZ=UTC0 touch -t 202510090853.20 root/date.txt
    ln -s date.txt root/date-link.txt
    "$image" --require-true "$fixtures/file-write-date.cl"
)
(
    cd "$work/default"
    "$image" --require-true "$fixtures/build-root.cl"
    test -z "$(find root -type f)"
)
(
    cd "$work/negative"
    ln -s "$(pwd -P)/out" root/symlink
    printf 'protected\n' > out/sentinel
    ln -s "$(pwd -P)/out/sentinel" root/link.txt
    "$image" --build-root="$(pwd -P)/root" --require-true "$fixtures/build-root-guard.cl"
    test "$(cat out/sentinel)" = protected
    test -L root/link.txt
    test ! -e out/no-dir
    test ! -e root/abort.txt
)
# The upstream bootstrap uses stdin in multiple independent host processes.
mkdir "$work/stdin"
(
    cd "$work/stdin"
    form='(with-open-file (s "stage-proof.txt" :direction :output :if-exists :supersede :if-does-not-exist :create) (write-line "stage-proof" s))'
    printf '%s\n' "$form" | "$image" --stdin --trace --step-limit=1000000000
    test ! -e stage-proof.txt
    printf '%s\n' "$form" | "$image" --stdin --trace --build-root="$(pwd -P)" --step-limit=1000000000
    test "$(cat stage-proof.txt)" = stage-proof
    printf '%s\n' '(with-open-file (s "stage-proof.txt") (assert (string= "stage-proof" (read-line s))))' |
        "$image" --stdin --trace --build-root="$(pwd -P)" --step-limit=1000000000
)
printf '%s\n' 'Build root persistence and isolation passed'
