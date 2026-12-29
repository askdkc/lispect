#!/bin/bash
# Sign a local release tag and optionally upload its canonical macOS pair.
set -euo pipefail
tag=${1:?usage: tools/signed-macos-asset.sh vX.Y.Z [--upload]}
mode=${2:-}
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && $# -le 2 && ( -z $mode || $mode == --upload ) ]] ||
    { echo "Expected vX.Y.Z and optional --upload" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
repo=askdkc/lispect
commit=$(git rev-parse --verify "refs/tags/$tag^{commit}")
name="lispect-${tag#v}-macos-arm64"
asset="$name.tar.gz"
dest="$root/target/developer-id/$tag"
mkdir -p "$dest"
work=$(mktemp -d "$dest/stage.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

if [[ ! -f "$dest/$asset" ]]; then
    # Build the trusted local release tag in isolation from work in progress.
    git archive "$commit" | tar -x -C "$work"
    (
        cd "$work"
        make arm64
        test "$(target/arm64/lispect --version)" = "lispect ${tag#v}"
        "$root/tools/release-arm64.sh"
    )
    mv "$work/target/release-arm64/$asset" "$dest/$asset"
fi
"$root/tools/check-signed-archive.sh" "$tag" "$dest/$asset" "$work/cli"
git show "$commit:compiler/lispect.lisp" > "$work/tag.lisp"
tar -xOzf "$dest/$asset" "$name/compiler/lispect.lisp" | cmp "$work/tag.lisp" -
test "$("$work/cli" --version)" = "lispect ${tag#v}"
cd "$dest"
shasum -a 256 "$asset" > "$asset.sha256"
cat "$asset.sha256"
if [[ $mode == --upload ]]; then
    test "$(gh api "repos/$repo/commits/$tag" --jq .sha)" = "$commit"
    gh release view "$tag" --repo "$repo" --json assets --jq '.assets[].name' > "$work/list"
    if grep -Fxq -e "$asset" -e "$asset.sha256" "$work/list"; then
        echo 'macOS release assets already exist. No changes made.' >&2
        exit 1
    fi
    gh release upload "$tag" "$asset" "$asset.sha256" --repo "$repo"
fi
