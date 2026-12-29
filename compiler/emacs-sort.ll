; Darwin arm64 Emacs ABI for the checked sort module. Each invocation owns
; its frame. Slot 0 is length, 1..4 point to input, keys, order and scratch.
; 5..6 hold predicate and key, 7..10 come from the configured host headers.
; 16..223 are the only cells addressable by the run scheduler.
declare void @lp_sort_abi(ptr)
declare ptr @xzalloc(i64)
declare void @record_unwind_protect_array(ptr,i64)
declare i64 @unbind_to(i64,i64)
declare i64 @Fsymbolp(i64)
declare i64 @Fcar_safe(i64)
declare i64 @indirect_function(i64)
declare i64 @Ffuncall(i64,ptr)
declare i64 @Fvaluelt(i64,i64)
declare void @abort() noreturn
declare void @memory_full(i64) noreturn
declare void @llvm.memmove.p0.p0.i64(ptr,ptr,i64,i1 immarg)
declare void @llvm.memset.p0.i64(ptr,i8,i64,i1 immarg)
declare i64 @rt_lp_sort_reverse(ptr,i64)
declare i64 @rt_lp_sort_minrun(i64)
declare i64 @rt_lp_sort_power(i64,i64,i64,i64)

define internal i64 @ts_minrun(i64 %n) alwaysinline {
  %r = call i64 @rt_lp_sort_minrun(i64 %n)
  ret i64 %r
}
define internal i64 @ts_power(i64 %a,i64 %b,i64 %c,i64 %n) alwaysinline {
  %r = call i64 @rt_lp_sort_power(i64 %a,i64 %b,i64 %c,i64 %n)
  ret i64 %r
}
define internal i64 @ts_symbol(i64 %x) alwaysinline {
  %r = call i64 @Fsymbolp(i64 %x)
  ret i64 %r
}
define internal i64 @ts_head(i64 %x) alwaysinline {
  %r = call i64 @Fcar_safe(i64 %x)
  ret i64 %r
}
define internal i64 @ts_indirect(i64 %x) alwaysinline {
  %r = call i64 @indirect_function(i64 %x)
  ret i64 %r
}
define internal i64 @ts_value_lt(i64 %x,i64 %y) alwaysinline {
  %r = call i64 @Fvaluelt(i64 %x,i64 %y)
  %v = icmp ne i64 %r, 0
  %b = zext i1 %v to i64
  ret i64 %b
}
define internal i64 @ts_call1(i64 %fn,i64 %x) alwaysinline {
  %argv = alloca [2 x i64], align 16
  %a = getelementptr i64, ptr %argv, i64 1
  store i64 %fn, ptr %argv
  store i64 %x, ptr %a
  %r = call i64 @Ffuncall(i64 2,ptr %argv)
  ret i64 %r
}
define internal i64 @ts_call2(i64 %fn,i64 %x,i64 %y) alwaysinline {
  %argv = alloca [3 x i64], align 16
  %a = getelementptr i64, ptr %argv, i64 1
  %b = getelementptr i64, ptr %argv, i64 2
  store i64 %fn, ptr %argv
  store i64 %x, ptr %a
  store i64 %y, ptr %b
  %r = call i64 @Ffuncall(i64 3,ptr %argv)
  %v = icmp ne i64 %r, 0
  %z = zext i1 %v to i64
  ret i64 %z
}
define internal i64 @ts_field(i64 %s,i64 %slot) alwaysinline {
  %ctx = inttoptr i64 %s to ptr
  %p = getelementptr i64, ptr %ctx, i64 %slot
  %v = load i64, ptr %p
  ret i64 %v
}
define internal i64 @ts_size(i64 %s) alwaysinline {
  %r = call i64 @ts_field(i64 %s,i64 0)
  ret i64 %r
}
define internal i64 @ts_pred(i64 %s) alwaysinline {
  %r = call i64 @ts_field(i64 %s,i64 5)
  ret i64 %r
}
define internal i64 @ts_keyfn(i64 %s) alwaysinline {
  %r = call i64 @ts_field(i64 %s,i64 6)
  ret i64 %r
}
define internal i64 @ts_autoload(i64 %s) alwaysinline {
  %r = call i64 @ts_field(i64 %s,i64 7)
  ret i64 %r
}
define internal i64 @ts_set_pred(i64 %s,i64 %v) alwaysinline {
  %ctx = inttoptr i64 %s to ptr
  %p = getelementptr i64, ptr %ctx, i64 5
  store i64 %v, ptr %p
  ret i64 0
}

; All array selection is static. Verify the full interval before forming
; an address. Unsigned comparisons reject negative offsets and lengths.
define internal ptr @ts_range(i64 %s,i64 %slot,i64 %i,i64 %count) alwaysinline {
  %ctx = inttoptr i64 %s to ptr
  %n = load i64, ptr %ctx
  %half = lshr i64 %n, 1
  %scratch = icmp eq i64 %slot, 4
  %len = select i1 %scratch, i64 %half, i64 %n
  %cells = icmp eq i64 %slot, 0
  %cap = select i1 %cells, i64 208, i64 %len
  %valid = icmp ule i64 %i, %cap
  %left = sub i64 %cap, %i
  %fits = icmp ule i64 %count, %left
  %ok = and i1 %valid, %fits
  br i1 %ok, label %access, label %invalid
invalid:
  call void @abort()
  unreachable
access:
  %bank = getelementptr i64, ptr %ctx, i64 16
  %field = getelementptr i64, ptr %ctx, i64 %slot
  %array = load ptr, ptr %field
  %base = select i1 %cells, ptr %bank, ptr %array
  %p = getelementptr i64, ptr %base, i64 %i
  ret ptr %p
}

define internal i64 @ts_move(i64 %s,i64 %dest,i64 %i,i64 %src,i64 %j,i64 %len) alwaysinline {
  %a = call ptr @ts_range(i64 %s,i64 %dest,i64 %i,i64 %len)
  %b = call ptr @ts_range(i64 %s,i64 %src,i64 %j,i64 %len)
  %bytes = shl i64 %len, 3
  call void @llvm.memmove.p0.p0.i64(ptr %a,ptr %b,i64 %bytes,i1 false)
  ret i64 0
}
define internal i64 @ts_shift(i64 %s,i64 %i,i64 %j,i64 %len) alwaysinline {
  %r = call i64 @ts_move(i64 %s,i64 3,i64 %i,i64 3,i64 %j,i64 %len)
  ret i64 %r
}
define internal i64 @ts_restore(i64 %s,i64 %i,i64 %j,i64 %len) alwaysinline {
  %r = call i64 @ts_move(i64 %s,i64 3,i64 %i,i64 4,i64 %j,i64 %len)
  ret i64 %r
}
define internal i64 @ts_save(i64 %s,i64 %j,i64 %len) alwaysinline {
  %r = call i64 @ts_move(i64 %s,i64 4,i64 0,i64 3,i64 %j,i64 %len)
  ret i64 %r
}
define internal i64 @ts_reverse(i64 %s,i64 %i,i64 %len) alwaysinline {
  %p = call ptr @ts_range(i64 %s,i64 3,i64 %i,i64 %len)
  %bytes = shl i64 %len, 3
  %r = call i64 @rt_lp_sort_reverse(ptr %p,i64 %bytes)
  ret i64 %r
}

; Zeroed keys are the only Lisp values in the workspace. Register the
; whole allocation for unwinding, but trace just its key prefix. Raw
; indices are never scanned as if they were Lisp objects.
define void @tim_sort(i64 %predicate,i64 %keyfn,ptr %seq,i64 %n,i1 zeroext %reverse) {
  %frame = alloca [224 x i64], align 16
  call void @llvm.memset.p0.i64(ptr %frame,i8 0,i64 1792,i1 false)
  %local = alloca [256 x i64], align 16
  %short = icmp ult i64 %n, 2
  br i1 %short, label %done, label %check
check:
  %too_big = icmp ugt i64 %n, 461168601842738790
  br i1 %too_big, label %oom, label %init
oom:
  call void @memory_full(i64 -1)
  unreachable
init:
  %s = ptrtoint ptr %frame to i64
  %input = getelementptr i64, ptr %frame, i64 1
  %keys = getelementptr i64, ptr %frame, i64 2
  %data = getelementptr i64, ptr %frame, i64 3
  %aux = getelementptr i64, ptr %frame, i64 4
  %pred = getelementptr i64, ptr %frame, i64 5
  %key = getelementptr i64, ptr %frame, i64 6
  %abi = getelementptr i64, ptr %frame, i64 7
  call void @lp_sort_abi(ptr %abi)
  %identity = call i64 @ts_field(i64 %s,i64 8)
  %valuelt = call i64 @ts_field(i64 %s,i64 9)
  %defaultpred = icmp eq i64 %predicate, %valuelt
  %defaultkey = icmp eq i64 %keyfn, %identity
  %fn = select i1 %defaultpred, i64 0, i64 %predicate
  %map = select i1 %defaultkey, i64 0, i64 %keyfn
  %keyed = icmp ne i64 %map, 0
  store i64 %fn, ptr %pred
  store i64 %map, ptr %key
  store i64 %n, ptr %frame
  store ptr %seq, ptr %input
  %roots = select i1 %keyed, i64 %n, i64 0
  %half = lshr i64 %n, 1
  %indices = add i64 %n, %half
  %slots = add i64 %indices, %roots
  %bytes = shl i64 %slots, 3
  %large = icmp ugt i64 %slots, 256
  %heap = or i1 %keyed, %large
  br i1 %heap, label %allocate, label %stack
allocate:
  %block = call ptr @xzalloc(i64 %bytes)
  call void @record_unwind_protect_array(ptr %block,i64 %roots)
  br label %run
stack:
  call void @llvm.memset.p0.i64(ptr %local,i8 0,i64 %bytes,i1 false)
  br label %run
run:
  %buffer = phi ptr [ %local, %stack ], [ %block, %allocate ]
  %k = select i1 %keyed, ptr %buffer, ptr %seq
  %order = getelementptr i64, ptr %buffer, i64 %roots
  %tmp = getelementptr i64, ptr %order, i64 %n
  store ptr %k, ptr %keys
  store ptr %order, ptr %data
  store ptr %tmp, ptr %aux
  %rev = zext i1 %reverse to i64
  %result = call i64 @ml_lp_ts_main(i64 %s,i64 %rev)
  br i1 %heap, label %release, label %done
release:
  %depth = call i64 @ts_field(i64 %s,i64 10)
  %ignored = call i64 @unbind_to(i64 %depth,i64 0)
  br label %done
done:
  ret void
}

; Only called by the checked immediate-integer path. ts_fix always
; returns a tagged fixnum, never a pointer derived from an index.
define internal i64 @ts_is_int(i64 %v) alwaysinline {
  %tag = and i64 %v, 3
  %ok = icmp eq i64 %tag, 2
  %r = zext i1 %ok to i64
  ret i64 %r
}
define internal i64 @ts_int(i64 %v) alwaysinline {
  %tag = and i64 %v, 3
  %valid = icmp eq i64 %tag, 2
  %x = ashr i64 %v, 2
  %r = select i1 %valid, i64 %x, i64 0
  ret i64 %r
}
define internal i64 @ts_fix(i64 %v) alwaysinline {
  %x = shl i64 %v, 2
  %r = or i64 %x, 2
  ret i64 %r
}
define internal i64 @ts_digit(i64 %v,i64 %shift) alwaysinline {
  %bits = and i64 %shift, 63
  %x = lshr i64 %v, %bits
  %r = and i64 %x, 127
  ret i64 %r
}
define internal i64 @ts_flip(i64 %s,i64 %len) alwaysinline {
  %p = call ptr @ts_range(i64 %s,i64 1,i64 0,i64 %len)
  %bytes = shl i64 %len, 3
  %r = call i64 @rt_lp_sort_reverse(ptr %p,i64 %bytes)
  ret i64 %r
}
