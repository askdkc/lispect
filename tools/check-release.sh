#!/usr/bin/env bash
# Check the complete release set without running code from downloaded archives.
set -euo pipefail
cd "$1"
shopt -s nullglob dotglob
files=(*)
mac=(lispect-*-macos-arm64.tar.gz)
if (( ${#files[@]} != 6 || ${#mac[@]} != 1 )) ||
   [[ ! ${mac[0]} =~ ^lispect-([0-9]+\.[0-9]+\.[0-9]+)-macos-arm64\.tar\.gz$ ]]; then
    echo "Expected three versioned archives and three checksums" >&2
    exit 1
fi
version=${BASH_REMATCH[1]}
if [[ -n ${2:-} && $2 != "v$version" ]]; then
    echo "Release tag $2 does not match lispect $version" >&2
    exit 1
fi
for platform in macos-arm64.tar.gz windows-x86_64.zip linux-x86_64.tar.gz; do
    file="lispect-$version-$platform"
    test -s "$file"
    sha256sum "$file" | cmp - "$file.sha256"
    echo "Verified $file"
done
