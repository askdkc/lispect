#!/usr/bin/env bash
# Keep the invocation last so a truncated curl response cannot start the install.
set -euo pipefail

install_package() {
    local src=$1 platform=$2 bin="$HOME/.local/bin" releases="$HOME/.local/share/lispect/releases"
    local dest backup launcher profile line='export PATH="$HOME/.local/bin:$PATH"'
    mkdir -p "$bin" "$releases"
    if [[ -e "$bin/lispect" && ! -L "$bin/lispect" && ! -f "$bin/lispect" ]]; then
        echo "Cannot replace $bin/lispect: expected a file or symlink." >&2
        exit 1
    fi
    dest=$(mktemp -d "$releases/$platform.XXXXXXXX")
    if [[ $platform == macos-arm64 ]]; then
        (cd "$src" && cp -R lispect LICENSE README.md Makefile bench bootstrap compiler docs emacs skills tests tools "$dest/")
        launcher=tools/lispect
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

    # Only use adjacent files when invoked from an extracted archive.
    # A piped installer must never trust the current working directory.
    if [[ -n ${BASH_SOURCE[0]:-} ]]; then
        src=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
        if [[ -x "$src/lispect" ]]; then
            if [[ $platform == macos-arm64 && -x "$src/tools/lispect" ]]; then
                codesign --verify --strict "$src/lispect"
            elif [[ $platform != linux-x86_64 || ! -x "$src/bin/lispect" ]]; then
                echo "Wrong package for $platform." >&2
                exit 1
            fi
            install_package "$src" "$platform"
            return
        fi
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
    install_package "$src" "$platform"
}

main
