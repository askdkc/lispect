#!/bin/sh
# Run from the unpacked macOS release. Keep the previous release for rollback.
set -eu
cd "$(dirname "$0")"
bin="$HOME/.local/bin"
releases="$HOME/.local/share/lispect/releases"
mkdir -p "$bin" "$releases"
if [ -e "$bin/lispect" ] && [ ! -L "$bin/lispect" ]; then
    echo "Move $bin/lispect aside before installing." >&2
    exit 1
fi
codesign --verify --strict ./lispect
dest=$(mktemp -d "$releases/macos-arm64.XXXXXXXX")
cp -R lispect LICENSE README.md Makefile bench bootstrap compiler docs emacs skills tests tools "$dest/"
"$dest/tools/lispect" --version
ln -s "$dest/tools/lispect" "$dest/command"
mv -fh "$dest/command" "$bin/lispect"
profile="${ZDOTDIR:-$HOME}/.zshrc"
line='export PATH="$HOME/.local/bin:$PATH"'
if ! grep -Fqx "$line" "$profile" 2>/dev/null; then
    printf '\n%s\n' "$line" >> "$profile"
fi
echo "Installed $bin/lispect. Open a new terminal to use lispect."
