#!/usr/bin/env bash
# Keep the invocation last so a truncated curl response cannot start the install.
set -euo pipefail

install_package() {
    local src=$1 platform=$2 bin="$HOME/.local/bin" releases="$HOME/.local/share/lispect/releases"
    local dest backup launcher profile item line='export PATH="$HOME/.local/bin:$PATH"'
    mkdir -p "$bin" "$releases"
    if [[ -e "$bin/lispect" && ! -L "$bin/lispect" && ! -f "$bin/lispect" ]]; then
        echo "Cannot replace $bin/lispect: expected a file or symlink." >&2
        exit 1
    fi
    dest=$(mktemp -d "$releases/$platform.XXXXXXXX")
    if [[ $platform == macos-arm64 ]]; then
        (cd "$src" && cp -R lispect LICENSE bench bootstrap compiler emacs tests tools "$dest/")
        # Older releases use a Makefile. Standalone builds carry editable
        # ports and relocatable libraries with their notices instead.
        for item in README.md Makefile docs skills ports emacs-libs; do
            if [[ -e "$src/$item" ]]; then
                cp -R "$src/$item" "$dest/"
            fi
        done
        if [[ -f "$src/tools/emacs-driver.lisp" ]]; then
            test -s "$dest/ports/emacs-31.1.90/units"
            if [[ -d "$src/emacs-libs" ]]; then
                test -s "$dest/emacs-libs/libraries"
            fi
        fi
        launcher=tools/lispect
        # The published 0.13.2 launcher requires both paths. Keep its signed
        # compiler intact and supply the defaults until the next release.
        if [[ ${3:-} == v0.13.2 ]]; then
            launcher=tools/lispect-cli
            cat > "$dest/$launcher" <<'LAUNCHER'
#!/bin/sh
set -eu
if [ "$#" -eq 2 ] && [ "$1" = emacs ] && [ "$2" = install ]; then
    set -- "$@" ../lispect-emacs31 "$HOME/Applications/Lispect Emacs 31.app"
fi
exec "$(dirname "$(realpath "$0")")/lispect" "$@"
LAUNCHER
            chmod 755 "$dest/$launcher"
        fi
    else
        (cd "$src" && cp -R lispect bin compiler examples LICENSE README.md rosetta "$dest/")
        launcher=bin/lispect
    fi
    "$dest/$launcher" --version
    ln -s "$dest/$launcher" "$dest/command"

    # Keep the current command in place until the replacement is ready.
    if [[ -f "$bin/lispect" && ! -L "$bin/lispect" ]]; then
        backup=$(mktemp -d "$bin/lispect-backup.XXXXXXXX")
        cp -p "$bin/lispect" "$backup/lispect"
        echo "Previous executable saved to $backup/lispect"
    fi
    if [[ $platform == macos-arm64 ]]; then
        mv -fh "$dest/command" "$bin/lispect"
        profile="${ZDOTDIR:-$HOME}/.zshrc"
    else
        mv -Tf "$dest/command" "$bin/lispect"
        if ! command -v clang >/dev/null; then
            echo 'Install Clang to use eval, build and run (Debian/Ubuntu: sudo apt install clang).' >&2
        fi
        case ${SHELL:-} in
            */zsh) profile="${ZDOTDIR:-$HOME}/.zshrc" ;;
            */bash) profile="$HOME/.bashrc" ;;
            *) profile="$HOME/.profile" ;;
        esac
    fi
    if ! grep -Fqx "$line" "$profile" 2>/dev/null; then
        printf '\n%s\n' "$line" >> "$profile"
    fi
    echo "Installed $bin/lispect. Open a new terminal to use lispect."
}

fetch() {
    curl -qfsSL --proto '=https' --retry 2 "$@"
}

main() {
    local repo=https://github.com/askdkc/lispect platform tag name archive url expected actual src
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64)
            platform=macos-arm64
            # Use Apple tar for libarchive metadata and BSD mv for -h.
            PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
            ;;
        Linux-x86_64) platform=linux-x86_64 ;;
        *) echo 'Lispect requires Apple silicon macOS or x86-64 Linux.' >&2; exit 1 ;;
    esac

    # Only the copy generated for an archive has an offline entry point.
    # Never infer the package location from bash's stdin or the caller's cwd.
    if [[ $1 == offline ]]; then
        src=$(cd -- "$(dirname -- "$0")" && pwd -P)
        if [[ $platform == macos-arm64 && -x "$src/tools/lispect" ]]; then
            codesign --verify --strict "$src/lispect"
        elif [[ $platform != linux-x86_64 || ! -x "$src/bin/lispect" ]]; then
            echo "Wrong package for $platform." >&2
            exit 1
        fi
        install_package "$src" "$platform"
        return
    fi

    url=$(fetch -o /dev/null -w '%{url_effective}' "$repo/releases/latest")
    tag=${url##*/}
    [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid release tag.' >&2; exit 1; }
    name=lispect-${tag#v}-$platform
    archive=$name.tar.gz
    url="$repo/releases/download/$tag/$archive"
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/lispect.XXXXXXXX")
    trap 'rm -rf -- "$tmp"' EXIT
    echo "Downloading Lispect $tag ($platform)"
    fetch "$url" -o "$tmp/$archive"
    fetch "$url.sha256" -o "$tmp/checksum"
    read -r expected _ < "$tmp/checksum"
    if [[ $platform == macos-arm64 ]]; then
        actual=$(shasum -a 256 < "$tmp/$archive")
    else
        actual=$(sha256sum < "$tmp/$archive")
    fi
    [[ ${actual%% *} == "$expected" ]] || { echo 'SHA-256 mismatch.' >&2; exit 1; }
    tar -xzf "$tmp/$archive" -C "$tmp"
    src="$tmp/$name"
    if [[ $platform == macos-arm64 ]]; then
        codesign --verify --strict -R='anchor apple generic and identifier "jp.co.clickeys.lispect" and certificate leaf[subject.OU] = "A5ADGHS2V7" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$src/lispect"
    fi
    install_package "$src" "$platform" "$tag"
}

main online
