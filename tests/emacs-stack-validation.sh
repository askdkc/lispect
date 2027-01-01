#!/bin/sh
# Synthetic modules and the guarded scratch buffer in careadlinkat. Run in the Lispect root with the ARM64 host,
# object emitter and linker (also called by emacs-standalone-native.sh).
set -eu
host=$1
obj=$2
link=$3
dir=$(mktemp -d "${LISPECT_STAGE_DIR:-${TMPDIR:-/tmp}}/stack-check.XXXXXXXX")
trap 'rm -rf -- "$dir"' EXIT
export LISPECT_STAGE_DIR="$dir" TMPDIR="$dir"
module=tests/emacs-stack-list.lisp
# Exit bits 0..3 are read-after-write, alias identity, retained first
# value and distinct allocations. A crash must never be a passing result.
expected=$({ sed '$d' compiler/lispect.lisp; cat tests/emacs-stack-reference.lisp; } |
  PATH=/nonexistent "$host" run --arm64 - "$module")
test "$expected" = 15
native_result() {
  printf 'obj %s\nlib /usr/lib/libSystem.B.dylib\n' "$dir/$1.o" > "$dir/manifest"
  PATH=/nonexistent "$link" "$dir/manifest" "$dir/$1"
  result=0
  PATH=/nonexistent "$dir/$1" || result=$?
  if [ "$result" != "$2" ]; then
    echo "ARM64 $1 returned $result, expected $2" >&2
    exit 1
  fi
}
PATH=/nonexistent "$obj" --unit "$module" "$dir/list.o"
native_result list "$expected"
# Exercise the same checked front end, encoder and linker as the editor.
PATH=/nonexistent "$obj" --unit tests/emacs-direct-values.lir "$dir/values.o"
native_result values 0
PATH=/nonexistent "$obj" --unit tests/emacs-direct-guard.lir "$dir/guarded.o"
native_result guarded 42
# argc == 2 is the first element beyond the global array. Require BRK
# (SIGTRAP on Darwin), not an unrelated crash or a returned value.
result=0
PATH=/nonexistent "$dir/guarded" outside || result=$?
test "$result" = 133
echo "Wide arithmetic, cyclic parallel copies and dynamic bounds trap passed"
PATH=/nonexistent "$obj" --unit tests/emacs-nested-aggregate.lisp "$dir/rect.o"
native_result rect 15
echo "Reference and ARM64 agree on value, alias, lifetime and identity"
cat > "$dir/probe.ll" <<'IR'
define i32 @main() {
entry:
  %a = alloca i64, align 8
  %b = alloca [40000 x i8], align 16
  %c = alloca i64, align 8
  store i64 7, ptr %a, align 8
  %n = load i64, ptr %a, align 8
  br label %body
body:
  %d = alloca i64, i64 %n, align 8
  %e = alloca i8, i64 %n, align 8
  %f = alloca [17120 x i8], align 8
  store i64 8, ptr %d, align 8
  %v = load i64, ptr %a, align 8
  %ok = icmp eq i64 %v, 7
  %ret = zext i1 %ok to i32
  ret i32 %ret
}
IR
PATH=/nonexistent "$obj" --port "$dir/probe.ll" "$dir/probe.o"
native_result probe 1
cat > "$dir/escape.ll" <<'IR'
define ptr @escaped(i1 %flag, ptr %other) {
entry:
  %a = alloca i64, align 8
  %b = getelementptr i8, ptr %a, i64 1
  br label %loop
loop:
  %v = phi ptr [ %b, %entry ], [ %next, %loop ]
  %next = select i1 %flag, ptr %other, ptr %v
  br i1 %flag, label %loop, label %exit
exit:
  ret ptr %next
}
IR
reject() {
  if "$1" "$2" "$3" "$dir/invalid.o" > "$dir/error" 2>&1; then
    echo "Expected $4 before object emission" >&2
    exit 1
  fi
  test ! -e "$dir/invalid.o"
  grep -F "$4" "$dir/error"
}
reject "$obj" --port "$dir/escape.ll" E_LIFETIME
# The scratch buffer is copied before return. Reversing that check or
# introducing a path around it must still reject the frame escape.
guard=ports/emacs-31.1.90/gnu/careadlinkat.lisp
"$obj" --unit "$guard" "$dir/guard.o"
sed 's/(branch 26 (6) (8))/(branch 26 (8) (6))/' "$guard" > "$dir/reversed.lisp"
reject "$obj" --unit "$dir/reversed.lisp" E_LIFETIME
sed 's/(branch 18 (20 "null") (3))/(branch 18 (20 15) (3))/' "$guard" > "$dir/bypass.lisp"
reject "$obj" --unit "$dir/bypass.lisp" E_LIFETIME
# Simulate independent backend regressions only in this private compiler.
# Production flags never turn validation off or inject faulty code.
cat > "$dir/faults.sed" <<'SED'
s/(when (= j 5)$/\(when (>= j 5)/
/^    (av-slots f live)/i\
    (when (= (get f 8) "_overlap") (move (ea-at f 1) (ea-off f 0)))
/^    (ea-function-label o name fun)/i\
    (when (= name "_alias") (move (at (ea-at f 1) 1) (pos (at (ea-at f 0) 1))))
/^    ; Validate patched CFG/i\
    (when (= name "_badshort") (arm-patch o (pos (at (at f 4) 1)) 3019898889))
/^    ; Verify the final assignment/i\
    (when (= (get f 8) "_regoverlap") (move (ea-place-reg f 0) first) (move (ea-place-reg f 1) first) (move pairs 4))
/^    (av-registers f preds added pinned)/i\
    (when (= (get f 8) "_pathoverlap") (move (ea-place-reg f 0) 20) (move (ea-place-reg f 1) 20) (put added "1"))
/^    (av-edge-calls f)/i\
    (when (= (get f 8) "_callcross") (move (ea-place-reg f 2) 5))
/^         (av-scalar-plan f id x)/i\
         (when (= (get f 8) "_scratchoverlap") (move (at (at seq 1) 2) 5))
/^    ; Validate patched CFG/i\
    (when (= name "_badbranch") (arm-patch o (pos (at (at f 4) 0)) 335544320))
/^    ; Validate patched CFG/i\
    (when (= name "_leafoverlap") (move (ea-place-reg f 2) (ea-reg f 1)))
SED
PATH=/nonexistent "$host" run --arm64 tools/emacs-prepare.lisp object |
  sed -f "$dir/faults.sed" |
  PATH=/nonexistent "$host" build --arm64 - -o "$dir/regressed"
reject "$dir/regressed" --unit "$module" E_LOOP
cat > "$dir/alias.ll" <<'IR'
define i32 @alias() {
entry:
  %a = alloca i64, align 8
  %b = alloca i64, align 8
  ret i32 0
}
IR
cat > "$dir/overlap.ll" <<'IR'
define i32 @overlap(i32 %a, i32 %b) {
entry:
  %v = add i32 %a, %b
  ret i32 %v
}
IR
cat > "$dir/branch.ll" <<'IR'
define i32 @badbranch() {
entry:
  br label %end
skipped:
  ret i32 1
end:
  ret i32 0
}
IR
cat > "$dir/short.ll" <<'IR'
define i32 @badshort(i1 %flag) {
entry:
  br i1 %flag, label %yes, label %no
yes:
  ret i32 1
no:
  ret i32 0
}
IR
cat > "$dir/regoverlap.ll" <<'IR'
define i32 @regoverlap() {
entry:
  %a = add i32 7, 4
  %b = add i32 3, 2
  %sum = sub i32 %a, %b
  ret i32 %sum
}
IR
cat > "$dir/pathoverlap.ll" <<'IR'
define i64 @pathoverlap(i64 %a, i64 %b) {
entry:
  %test = icmp ne i64 %a, 0
  br i1 %test, label %left, label %right
left:
  %sum = add i64 %a, %b
  ret i64 %sum
right:
  ret i64 %b
}
IR
sed 's/pathoverlap/leafoverlap/' "$dir/pathoverlap.ll" > "$dir/leafoverlap.ll"
cat > "$dir/callcross.ll" <<'IR'
declare void @ordinary()
define i64 @callcross(ptr %a, i1 %choose) {
entry:
  %bits = ptrtoint ptr %a to i64
  br i1 %choose, label %left, label %right
left:
  call void @ordinary()
  br label %relay
relay:
  br label %end
right:
  br label %end
end:
  %v = phi i64 [ %bits, %relay ], [ %bits, %right ]
  ret i64 %v
}
IR
cat > "$dir/scratchoverlap.ll" <<'IR'
declare ptr @other(ptr)
define i64 @scratchoverlap(ptr %input, ptr %rhs) {
entry:
  %result = call ptr @other(ptr %input)
  %a = ptrtoint ptr %result to i64
  %b = ptrtoint ptr %rhs to i64
  %next = add i64 %a, 1
  %difference = sub i64 %next, %b
  ret i64 %difference
}
IR
for name in alias overlap branch short regoverlap pathoverlap leafoverlap callcross scratchoverlap; do
  "$obj" --port "$dir/$name.ll" "$dir/$name.o"
done
reject "$dir/regressed" --port "$dir/alias.ll" E_ALIAS
reject "$dir/regressed" --port "$dir/overlap.ll" E_LIFETIME
reject "$dir/regressed" --port "$dir/branch.ll" E_TRANSLATION
reject "$dir/regressed" --port "$dir/short.ll" E_TRANSLATION
reject "$dir/regressed" --port "$dir/regoverlap.ll" E_LIFETIME
reject "$dir/regressed" --port "$dir/pathoverlap.ll" "overlapping register paths"
reject "$dir/regressed" --port "$dir/leafoverlap.ll" "overlapping leaf registers"
reject "$dir/regressed" --port "$dir/callcross.ll" "volatile edge crosses a call"
reject "$dir/regressed" --port "$dir/scratchoverlap.ll" "scalar plan overwrites an SSA register"
