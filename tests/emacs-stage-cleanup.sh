#!/bin/sh
# Exercise only the launcher's exit handler, without invoking Lispect.
set -eu
root=$(mktemp -d "${TMPDIR:-/tmp}/lispect-stage-test.XXXXXXXX")
trap 'rm -rf -- "$root"' EXIT
root=$(cd "$root" && pwd -P)
sed -n '/^cleanup_emacs_stages() {$/,/^}$/p' tools/lispect > "$root/handler"
mkdir "$root/Final App.app" "$root/build cache" "$root/.lispect-install.other.12345678"
for kind in app project; do
    control=$(mktemp -d "$root/lispect-cleanup.XXXXXXXX")
    stage=$(mktemp -d "$root/.lispect-install.${control##*.}.XXXXXXXX")
    mkdir -p "$stage/Incomplete App.app/Contents"
    ln -s "$root/Final App.app" "$stage/keep"
    ln -s "$stage" "$control/$kind"
    status=0
    LISPECT_CLEANUP_DIR="$control" /bin/sh -ec '
        . "$1"
        trap cleanup_emacs_stages EXIT
        exit 42
    ' sh "$root/handler" || status=$?
    test "$status" = 42
    test ! -e "$stage"
    test ! -e "$control"
    test -d "$root/Final App.app"
    test -d "$root/build cache"
    test -d "$root/.lispect-install.other.12345678"
done
echo "Failure cleanup preserved the exit code, destination, cache and unrelated stage"
