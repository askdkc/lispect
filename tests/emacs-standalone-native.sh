#!/bin/sh
# All outputs stay in a private test directory. No editor build or
# installed Emacs is required. Run from the repository root.
set -eu
/bin/sh tests/emacs-stage-cleanup.sh
host=$1
case "$host" in /*) ;; *) host="$PWD/$host" ;; esac
scratch="${LISPECT_STAGE_DIR:-${TMPDIR:-/tmp}}"
scratch=$(cd "$scratch" && pwd -P)
dir=$(mktemp -d "$scratch/lispect-standalone.XXXXXXXX")
trap 'rm -rf -- "$dir"' EXIT
export TMPDIR="$dir" LISPECT_STAGE_DIR="$dir"
lp() { PATH=/nonexistent "$host" "$@"; }
lane() { lp run --arm64 tools/emacs-prepare.lisp "$@"; }
lp run --arm64 tests/emacs-binary.lisp "$dir"
lp run --arm64 tests/emacs-files.lisp "$dir"
{ lane driver | sed '$d'; cat tests/emacs-driver.lisp; } | lp run --arm64 - "$dir"
lane emacs "$host" "$dir/lispect-emacs"
cat > "$dir/abi" <<'ABI'
("31.1.90" "aarch64-apple-darwin27.3.0" 2305843009213693951 t "d071bfd0" "f002cc8024e9e7680ce143369fd93399546b5774f23e1c519f0e74136582f9ea" "--with-ns --with-native-compilation=yes --with-tree-sitter --with-gnutls  CFLAGS=-O2 CPPFLAGS=-I/opt/homebrew/include LDFLAGS=-L/opt/homebrew/lib" 0)
ABI
{ lane driver | sed '$d'; cat tests/emacs-eln-journal.lisp; } | lp run --arm64 - "$dir" "$dir" "$dir/abi"
printf ';;; example -*- lexical-binding:t -*-\n(defconst text "\000\356\200\200a")\n' > "$dir/binary source.el"
printf ';;; -*- no-byte-compile: t -*-\n(provide (quote source-only))\n' > "$dir/source only.el"
printf '%s\n' "$dir/binary source.el" "$dir/a.el" "$dir/a.lisp" \
       "$dir/source only.el" "$dir/b.el" "$dir/b.lisp" > "$dir/convert"
PATH=/nonexistent "$dir/lispect-emacs" emit-lispect --inventory "$dir/convert" > "$dir/actual"
printf 'B %s\nS %s\n' "$dir/a.el" "$dir/b.el" > "$dir/expected"
cmp "$dir/actual" "$dir/expected"
printf '%s\n' "$dir/a.lisp" "$dir/a copy.el" "" "$dir/b.lisp" "$dir/b copy.el" "" > "$dir/project"
PATH=/nonexistent "$dir/lispect-emacs" project-elisp --files "$dir/project"
cmp "$dir/binary source.el" "$dir/a copy.el"
cmp "$dir/source only.el" "$dir/b copy.el"
printf '%s\n' 'Elisp module round trip, binary literals and byte compiler inventory passed'
# A minimal executable exercises the direct assembler and linker.
lane object "$host" "$dir/lispect-object"
lane link "$host" "$dir/lispect-link"
cat > "$dir/simple.s" <<'ARM'
.text
.globl _main
.p2align 2
_main:
mov x0,#0
ret
ARM
PATH=/nonexistent "$dir/lispect-object" --asm "$dir/simple.s" "$dir/simple.o"
printf 'obj %s\nlib /usr/lib/libSystem.B.dylib\n' "$dir/simple.o" > "$dir/objects"
PATH=/nonexistent "$dir/lispect-link" "$dir/objects" "$dir/simple"
PATH=/nonexistent "$dir/simple"
PATH=/nonexistent /usr/bin/codesign --verify --strict "$dir/simple"
if PATH=/nonexistent "$dir/lispect-link" "$dir/objects" "$dir/simple" 2>/dev/null; then
    echo "Linker overwrote an existing file" >&2
    exit 1
fi
printf '%s\n' 'Freestanding ARM64 assembler, executable linker and exclusive publication passed'

# draw_glyphs pushes a new glyph_string per visit to the same block.
# Reusing an entry slot makes the second node point back to itself.
cat > "$dir/loop-stack.ll" <<'IR'
define i32 @main() {
entry:
  br label %body
body:
  %prev = phi ptr [ null, %entry ], [ %current, %body ]
  %current = alloca [272 x i8], align 8
  store ptr %prev, ptr %current, align 8
  %first = icmp eq ptr %prev, null
  br i1 %first, label %body, label %end
end:
  %tail = load ptr, ptr %prev, align 8
  %cycle = icmp ne ptr %tail, null
  %result = zext i1 %cycle to i32
  ret i32 %result
}
IR
PATH=/nonexistent "$dir/lispect-object" --port "$dir/loop-stack.ll" "$dir/loop-stack.o"
printf 'obj %s\nlib /usr/lib/libSystem.B.dylib\n' "$dir/loop-stack.o" > "$dir/loop-input"
PATH=/nonexistent "$dir/lispect-link" "$dir/loop-input" "$dir/loop-stack"
PATH=/nonexistent "$dir/loop-stack"
printf '%s\n' 'Distinct live stack objects across loop iterations passed'
sh tests/emacs-stack-validation.sh "$host" "$dir/lispect-object" "$dir/lispect-link"
