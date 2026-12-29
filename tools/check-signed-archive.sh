#!/bin/bash
# Extract only the expected file. Never run a downloaded release in the signing job.
set -euo pipefail
tag=${1:?missing version tag}
archive=${2:?missing archive}
output=${3:?missing output path}
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
name="lispect-${tag#v}-macos-arm64"
test "$(basename "$archive")" = "$name.tar.gz"
tar -xOzf "$archive" "$name/lispect" > "$output"
chmod 755 "$output"
"$(dirname "$0")/macos-signature.sh" "$output"
