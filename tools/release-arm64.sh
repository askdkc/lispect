#!/bin/sh
# Developer ID by default. The explicit CI mode keeps the ad hoc signature.
# Run at repository root after make test-arm64.
set -eu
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
cp docs/arm64.md "$dir/README.md"
cp LICENSE "$dir/"
cp compiler/lispect.h compiler/lispect-metal.h "$dir/compiler/"
cp compiler/lispect-mlx.h compiler/jpeg.lisp "$dir/compiler/"
cp tools/lispect-mlx tools/lispect-suite "$dir/tools/"
cp tests/vision.lisp tests/vision.json "$dir/tests/"
cp docs/mlx.md docs/reasoning.md docs/validation.md "$dir/docs/"
mkdir -p "$dir/skills"
cp -R skills/lispect-reasoning "$dir/skills/"
case "${1-}" in
  --cross) ;;
  --ad-hoc)
    codesign --verify --strict "$dir/lispect"
    codesign -dvv "$dir/lispect" 2>&1 | grep -i adhoc
    ;;
  "")
    codesign --force --options runtime --timestamp --identifier "$identifier" \
        --sign "${LISPECT_SIGN_IDENTITY:-Developer ID Application}" "$dir/lispect"
    codesign --verify --strict "$dir/lispect"
    details=$(codesign -dvvv "$dir/lispect" 2>&1)
    printf '%s\n' "$details" | grep -Fx "Identifier=$identifier"
    printf '%s\n' "$details" | grep '^Authority=Developer ID Application:'
    printf '%s\n' "$details" | grep '^Timestamp='
    printf '%s\n' "$details" | grep 'flags=.*runtime'
    ;;
  *) echo "usage: $0 [--ad-hoc|--cross]" >&2; exit 2 ;;
esac
(
    cd "$tmp"
    COPYFILE_DISABLE=1 tar -czf "$name.tar.gz" "$name"
    mkdir verify
    tar -xzf "$name.tar.gz" -C verify
    cd "verify/$name"
    if [ "${1-}" = --cross ]; then
        export LISPECT_RUNTIME_DIR="$PWD/compiler"
        test "$("$runner" ./lispect --version)" = "lispect $version"
        "$runner" ./lispect check-mlx tests/vision.lisp
        test "$("$runner" ./lispect eval '(+ 20 22)')" = 42
        "$runner" ./lispect emit-c compiler/lispect.lisp > compiler.c
        cmp compiler.c "$tmp/../../x86_64/bootstrap.c"
    else
        codesign --verify --strict ./lispect
        test "$(./lispect --version)" = "lispect $version"
        unset LISPECT_MLX_COMPILER
        tools/lispect-mlx check tests/vision.lisp
        PATH=/nonexistent ./lispect build compiler/lispect.lisp -o second
        PATH=/nonexistent ./second build compiler/lispect.lisp -o third
        PATH=/nonexistent ./lispect build --arm64-reference compiler/lispect.lisp -o reference
        cmp second third
        cmp second reference
        codesign --verify --strict second
        test "$(printf '(print (* 6 7))\n' | PATH=/nonexistent ./third run -)" = 42
    fi
    cd "$tmp"
    shasum -a 256 "$name.tar.gz" > "$name.tar.gz.sha256"
    mv "$name.tar.gz" "$name.tar.gz.sha256" "$dest/"
)
printf 'Verified release archive %s/%s.tar.gz\n' "$dest" "$name"
