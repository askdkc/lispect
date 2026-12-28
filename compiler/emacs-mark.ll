; Darwin ARM64 primitives for the checked Lispect mark-stack module.
; All slot accesses use a checked 16-byte entry. The caller owns the
; array of Lisp_Object words until the synchronous traversal returns.
@ml_data = internal global ptr null, align 8
@ml_capacity = internal global i64 0, align 8
@ml_sp = internal global i64 0, align 8

define internal i64 @gc_size() alwaysinline {
  %n = load i64, ptr @ml_capacity
  ret i64 %n
}
define internal i64 @gc_depth() alwaysinline {
  %n = load i64, ptr @ml_sp
  ret i64 %n
}
define internal i64 @gc_set_depth(i64 %n) alwaysinline {
  store i64 %n, ptr @ml_sp
  ret i64 0
}
define internal i64 @gc_finish(i64 %entry, i64 %index) alwaysinline {
  store i64 %index, ptr @ml_sp
  ret i64 0
}
define internal i64 @gc_take_buffer() alwaysinline {
  %p = load ptr, ptr @ml_data
  %v = ptrtoint ptr %p to i64
  ret i64 %v
}
define internal i64 @gc_install(i64 %base, i64 %capacity) alwaysinline {
  %p = inttoptr i64 %base to ptr
  store ptr %p, ptr @ml_data
  store i64 %capacity, ptr @ml_capacity
  ret i64 0
}
define internal i64 @gc_slot(i64 %index) alwaysinline {
  %base = load ptr, ptr @ml_data
  %cap = load i64, ptr @ml_capacity
  %valid = icmp ult i64 %index, %cap
  %live = icmp ne ptr %base, null
  %ok = and i1 %valid, %live
  br i1 %ok, label %good, label %error
error:
  call void @lp_host_invalid()
  unreachable
good:
  %p = getelementptr [2 x i64], ptr %base, i64 %index
  %v = ptrtoint ptr %p to i64
  ret i64 %v
}
define internal i64 @gc_count(i64 %entry) alwaysinline {
  %p = inttoptr i64 %entry to ptr
  %n = load i64, ptr %p
  ret i64 %n
}
define internal i64 @gc_value(i64 %entry) alwaysinline {
  %p = inttoptr i64 %entry to ptr
  %q = getelementptr i64, ptr %p, i64 1
  %v = load i64, ptr %q
  ret i64 %v
}
define internal i64 @gc_set_count(i64 %entry, i64 %n) alwaysinline {
  %p = inttoptr i64 %entry to ptr
  store i64 %n, ptr %p
  ret i64 0
}
define internal i64 @gc_set_value(i64 %entry, i64 %v) alwaysinline {
  %p = inttoptr i64 %entry to ptr
  %q = getelementptr i64, ptr %p, i64 1
  store i64 %v, ptr %q
  ret i64 0
}
define internal i64 @gc_load_word(i64 %entry) alwaysinline {
  %v = call i64 @gc_value(i64 %entry)
  %p = inttoptr i64 %v to ptr
  %word = load i64, ptr %p
  ret i64 %word
}
define internal i64 @gc_skip(i64 %entry) alwaysinline {
  %p = inttoptr i64 %entry to ptr
  call void @lp_host_skip(ptr %p)
  ret i64 0
}
define internal i64 @gc_visit(i64 %v) alwaysinline {
  %p = inttoptr i64 %v to ptr
  call void @lp_host_visit(ptr %p)
  ret i64 0
}
define internal i64 @host_bad_stack() alwaysinline {
  call void @lp_host_invalid()
  unreachable
}
define internal i64 @host_oom(i64 %n) alwaysinline {
  call void @memory_full(i64 %n)
  unreachable
}
declare i64 @rt_lp_capacity(i64, i64, i64, i64)
define internal i64 @host_capacity(i64 %old, i64 %inc, i64 %limit, i64 %width) alwaysinline {
  %n = call i64 @rt_lp_capacity(i64 %old, i64 %inc, i64 %limit, i64 %width)
  ret i64 %n
}
define internal i64 @ml_lp_xrealloc(i64 %base, i64 %size) alwaysinline {
  %p = inttoptr i64 %base to ptr
  %q = call ptr @xrealloc(ptr %p, i64 %size)
  %r = ptrtoint ptr %q to i64
  ret i64 %r
}

; Original Emacs entry points. Keep these signatures in sync with lisp.h.
define void @mark_object(ptr %obj) {
  %v = ptrtoint ptr %obj to i64
  call i64 @ml_lp_mark_object(i64 %v)
  ret void
}
define void @mark_objects(ptr %obj, i64 %n) {
  %v = ptrtoint ptr %obj to i64
  call i64 @ml_lp_mark_objects(i64 %v, i64 %n)
  ret void
}
define void @process_mark_stack(i64 %base) {
  call i64 @ml_lp_process_mark_stack(i64 %base)
  ret void
}
define void @grow_mark_stack() {
  call i64 @ml_lp_grow_mark_stack()
  ret void
}
define zeroext i1 @mark_stack_empty_p() alwaysinline {
  %r = call i64 @ml_lp_mark_stack_empty_p()
  %empty = trunc i64 %r to i1
  ret i1 %empty
}
define void @mark_stack_push_value(ptr %obj) alwaysinline {
  %v = ptrtoint ptr %obj to i64
  call i64 @ml_lp_mark_stack_push_value(i64 %v)
  ret void
}
define void @mark_stack_push_values(ptr %obj, i64 %n) alwaysinline {
  %v = ptrtoint ptr %obj to i64
  call i64 @ml_lp_mark_stack_push_values(i64 %v, i64 %n)
  ret void
}
define ptr @mark_stack_pop() {
  %v = call i64 @ml_lp_mark_stack_pop()
  %p = inttoptr i64 %v to ptr
  ret ptr %p
}
