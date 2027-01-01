#!/bin/sh
# Developer ID by default. The CI previews keep their ad hoc signatures.
# Run at repository root after make test-arm64.
set -eu
scripts=$(cd "$(dirname "$0")" && pwd)
if [ "${1-}" = --cross ]; then
    runner="$PWD/target/linux-vm/runner"
    version=$("$runner" target/arm64/lispect --version | awk '{print $2}')
else
    version=$(target/arm64/lispect --version | awk '{print $2}')
fi
name="lispect-$version-macos-arm64"
identifier=jp.co.clickeys.lispect
dest="$PWD/target/release-arm64"
mkdir -p "$dest"
tmp=$(mktemp -d "$dest/stage.XXXXXXXX")
dir="$tmp/$name"
mkdir -p "$dir/compiler" "$dir/tools" "$dir/tests" "$dir/docs"
cp target/arm64/lispect "$dir/lispect"
cp compiler/lispect.lisp "$dir/compiler/"
cp docs/macos-install.md "$dir/README.md"
cp docs/arm64.md docs/emacs-macos.ja.md "$dir/docs/"
cp LICENSE "$dir/"
cp compiler/lispect.h compiler/lispect-metal.h "$dir/compiler/"
cp compiler/lispect-mlx.h compiler/lispect-window.h compiler/jpeg.lisp "$dir/compiler/"
cp tools/lispect-mlx tools/lispect-suite "$dir/tools/"
# The signed CLI dispatches to tools/lispect next to it. Compile the Emacs
# tools on demand with that CLI, without bootstrapping from a checkout.
sh tools/package-installer.sh "$dir/install.sh"
mkdir -p "$dir/bootstrap" "$dir/bench/emacs/core" "$dir/emacs"
{ echo 'LISPECT_PREBUILT := lispect'; cat Makefile; } > "$dir/Makefile"
cp bootstrap/native.lisp "$dir/bootstrap/"
cp compiler/llvm-import.lisp compiler/native-ir.lisp compiler/ir-*.lisp compiler/emacs-*.lisp "$dir/compiler/"
cp emacs/*.lisp emacs/*.el "$dir/emacs/"
mkdir -p "$dir/ports"
cp -R ports/emacs-31.1.90 "$dir/ports/"
# Resolve runtime libraries once, on the release Mac. The installed
# compiler can then link and load the editor without a Homebrew prefix.
if [ -n "${LISPECT_EMACS_LIBS:-}" ]; then
    test -f "$LISPECT_EMACS_LIBS/libraries"
    cp -R "$LISPECT_EMACS_LIBS" "$dir/emacs-libs"
elif [ "${1-}" != --cross ] && [ "${1-}" != --ad-hoc ]; then
    host="$PWD/target/arm64/lispect"
    "$host" run --arm64 tools/emacs-prepare.lisp runtime "$host" "$tmp/emacs-runtime"
    "$tmp/emacs-runtime" package ports/emacs-31.1.90/libraries "$dir/emacs-libs"
fi
cp tools/lispect tools/compile-file tools/go-compile.go tools/php-compile.py tools/apple-compile.py tools/swift-ownership.py tools/native-unit.py tools/emacs-* "$dir/tools/"
cp tools/ownership-build.py tools/objc-closed.py tools/closed_link.py tools/c-family-closed.py tools/closed_vtable.py "$dir/tools/"
mkdir -p "$dir/tools/lispect_sil"
cp tools/lispect_sil/*.py "$dir/tools/lispect_sil/"
mkdir -p "$dir/tools/lispect_optimizer" "$dir/bench/native"
cp tools/lispect-autotune "$dir/tools/"
cp tools/lispect_optimizer/*.py "$dir/tools/lispect_optimizer/"
cp bench/native/optimizer_stats.py "$dir/bench/native/"
cp bench/emacs/editor.lisp bench/emacs/verify.lisp "$dir/bench/emacs/"
cp bench/emacs/core/*.awk bench/emacs/core/*.c bench/emacs/core/*.h \
   bench/emacs/core/*.el bench/emacs/core/*.lisp bench/emacs/core/*.ll \
   bench/emacs/core/*.py bench/emacs/core/source.sha256 "$dir/bench/emacs/core/"
cp tests/emacs-* "$dir/tests/"
cp tests/vision.lisp tests/vision.json tests/attention.lisp "$dir/tests/"
cp docs/mlx.md docs/reasoning.md docs/validation.md "$dir/docs/"
mkdir -p "$dir/skills"
cp -R skills/lispect-reasoning "$dir/skills/"
case "${1-}" in
  --cross) ;;
  --ad-hoc)
    codesign --verify --strict "$dir/lispect"
    codesign -dvv "$dir/lispect" 2>&1 | grep -i adhoc
    ;;
  --notarized)
    "$scripts/macos-signature.sh" "$dir/lispect"
    test "$(shasum -a 256 "$dir/lispect" | cut -d' ' -f1)" = "${LISPECT_SIGNED_SHA256:?missing notarized digest}"
    codesign --verify --strict --check-notarization "$dir/lispect"
    ;;
  ""|--notarize)
    codesign --force --options runtime --timestamp --identifier "$identifier" \
        --sign "${LISPECT_SIGN_IDENTITY:-Developer ID Application}" "$dir/lispect"
    if [ "${1-}" = --notarize ]; then
        "$scripts/notarize-macos.sh" "$dir/lispect"
    else
        "$scripts/macos-signature.sh" "$dir/lispect"
    fi
    ;;
  *) echo "usage: $0 [--ad-hoc|--cross|--notarize|--notarized]" >&2; exit 2 ;;
esac
(
    cd "$tmp"
    if [ "$(uname -s)" = Darwin ]; then
        COPYFILE_DISABLE=1 /usr/bin/tar --no-xattrs --no-mac-metadata -czf "$name.tar.gz" "$name"
    else
        tar -czf "$name.tar.gz" "$name"
    fi
    mkdir verify
    tar -xzf "$name.tar.gz" -C verify
    cd "verify/$name"
    cmp "$dir/lispect" ./lispect
    case "${1-}" in
        --cross|--ad-hoc) ;;
        *) test -s emacs-libs/libraries ;;
    esac
    python3 -B tests/emacs-standalone.py
    if [ "${1-}" = --cross ]; then
        export LISPECT_RUNTIME_DIR="$PWD/compiler"
        test "$("$runner" ./lispect --version)" = "lispect $version"
        "$runner" ./lispect check-mlx tests/vision.lisp
        "$runner" ./lispect check-mlx tests/attention.lisp
        test "$("$runner" ./lispect eval '(+ 20 22)')" = 42
        "$runner" ./lispect emit-c compiler/lispect.lisp > compiler.c
        cmp compiler.c "$tmp/../../x86_64/bootstrap.c"
    else
        codesign --verify --strict ./lispect
        test "$(./lispect --version)" = "lispect $version"
        tools/lispect-autotune --help >/dev/null
        printf '(quit)\n:help\n' | ./lispect > "$tmp/repl.log" 2>&1
        test ! -s "$tmp/repl.log"
        # Exercise both entry points outside the archive without a checkout.
        (
            export HOME="$tmp/home"
            unset ZDOTDIR LISPECT_RUNTIME_DIR
            mkdir -p "$HOME/.local/bin"
            echo previous > "$HOME/.local/bin/lispect"
            ./install.sh
            ./install.sh
            test "$(cat "$HOME"/.local/bin/lispect-backup.*/lispect)" = previous
            test "$(grep -c 'local/bin' "$HOME/.zshrc")" = 1
            # A fresh zsh must find the installed command without a manual PATH edit.
            PATH=/usr/bin:/bin:/usr/sbin:/sbin ZDOTDIR="$HOME" /bin/zsh -ic \
                '[[ "$(command -v lispect)" == "$HOME/.local/bin/lispect" ]] && lispect --version' \
                | grep -Fx "lispect $version"
            export PATH="$HOME/.local/bin:$PATH"
            mkdir -p "$tmp/source/src" "$tmp/source/lisp" "$tmp/lispect-emacs31"
            touch "$tmp/source/src/alloc.c"
            cd "$tmp/source"
            test "$(lispect eval '(+ 20 22)')" = 42
            for cli in "$tmp/verify/$name/lispect" lispect; do
                compiler=$(command -v "$cli")
                PATH=/nonexistent "$compiler" compile --help | grep -q -- '--emit-lispect'
                PATH=/nonexistent "$compiler" compile "$tmp/source" --plan > "$tmp/out" 2>&1 && exit 1
                grep -Fq 'Missing or changed source for the Emacs 31.1.90 port:' "$tmp/out"
                test ! -e "$tmp/source-lispect-build"
                "$cli" emacs cross all > "$tmp/out" 2>&1 && exit 1
                grep -q 'Use a fresh WORK directory' "$tmp/out"
                "$cli" emacs install > "$tmp/out" 2>&1 && exit 1
                grep -q 'Expected Lispect.app and editor/commands.eln' "$tmp/out"
            done
            cd "$(dirname "$(realpath "$HOME/.local/bin/lispect")")/.."
            make emacs-core emacs-module
            python3 tests/emacs-abi.py target/arm64/lispect-emacs
        )
        unset LISPECT_MLX_COMPILER
        tools/lispect-mlx check tests/vision.lisp
        tools/lispect-mlx check tests/attention.lisp
        PATH=/nonexistent ./lispect build compiler/lispect.lisp -o second
        PATH=/nonexistent ./second build compiler/lispect.lisp -o third
        PATH=/nonexistent ./lispect build --arm64-reference compiler/lispect.lisp -o reference
        cmp second third
        # Match the two independent fixed points exercised by tests/arm64.lisp.
        # Each compiler must reproduce the other backend's bytes as well.
        PATH=/nonexistent ./reference build --arm64 compiler/lispect.lisp -o from-reference
        PATH=/nonexistent ./second build --arm64-reference compiler/lispect.lisp -o from-second
        cmp second from-reference
        cmp reference from-second
        codesign --verify --strict second
        codesign --verify --strict reference
        test "$(printf '(print (* 6 7))\n' | PATH=/nonexistent ./third run -)" = 42
    fi
    cd "$tmp"
    shasum -a 256 "$name.tar.gz" > "$name.tar.gz.sha256"
    mv "$name.tar.gz" "$name.tar.gz.sha256" "$dest/"
)
printf 'Verified release archive %s/%s.tar.gz\n' "$dest" "$name"
