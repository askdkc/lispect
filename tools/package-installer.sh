#!/bin/sh
# The web installer always downloads. Only an unpacked release installs locally.
set -eu
test "$(tail -n 1 install.sh)" = 'main online'
sed '$s/^main online$/main offline/' install.sh > "$1"
chmod 755 "$1"
