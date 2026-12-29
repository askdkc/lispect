; Leaf operations for the pinned Darwin Lisp_Object layout. Each access
; checks the tag at the point of use. No untagged address leaves a leaf.
declare i64 @dp_positions()
declare void @lp_wrong_list(i64) noreturn
declare void @lp_wrong_cons(i64) noreturn
declare void @abort() noreturn

define internal i64 @dp_invalid() alwaysinline {
  call void @abort()
  unreachable
}
define internal i64 @dp_bad_list(i64 %x) alwaysinline {
  call void @lp_wrong_list(i64 %x)
  unreachable
}
define internal i64 @dp_bad_cons(i64 %x) alwaysinline {
  call void @lp_wrong_cons(i64 %x)
  unreachable
}
define internal i64 @dp_nil() alwaysinline {
  ret i64 0
}
define internal i64 @dp_true() alwaysinline {
  ret i64 48
}
define internal i64 @dp_tag(i64 %x) alwaysinline {
  %tag = and i64 %x, 7
  ret i64 %tag
}
define internal i64 @dp_fix(i64 %x) alwaysinline {
  %tag = and i64 %x, 3
  %ok = icmp eq i64 %tag, 2
  %n = ashr i64 %x, 2
  %value = select i1 %ok, i64 %n, i64 -1
  ret i64 %value
}
define internal ptr @dp_base(i64 %x,i64 %tag) alwaysinline {
  %t = and i64 %x, 7
  %match = icmp eq i64 %t, %tag
  %present = icmp ugt i64 %x, 7
  %ok = and i1 %match, %present
  br i1 %ok, label %access, label %invalid
access:
  %addr = and i64 %x, -8
  %ptr = inttoptr i64 %addr to ptr
  ret ptr %ptr
invalid:
  call void @abort()
  unreachable
}
define internal i64 @dp_bytes(i64 %x) alwaysinline {
  %p = call ptr @dp_base(i64 %x,i64 4)
  %field = getelementptr i64, ptr %p, i64 1
  %len = load i64, ptr %field
  ret i64 %len
}
define internal i64 @dp_header(i64 %x) alwaysinline {
  %p = call ptr @dp_base(i64 %x,i64 5)
  %h = load i64, ptr %p
  ret i64 %h
}
define internal i64 @dp_slot(i64 %x,i64 %kind,i64 %i) alwaysinline {
  %p = call ptr @dp_base(i64 %x,i64 5)
  %h = load i64, ptr %p
  %bits = and i64 %h, 4611686019484352512
  %code = shl i64 %kind, 24
  %wanted = or i64 %code, 4611686018427387904
  %match = icmp eq i64 %bits, %wanted
  %size = and i64 %h, 4095
  %enough = icmp uge i64 %size, %i
  %ok = and i1 %match, %enough
  br i1 %ok, label %access, label %invalid
access:
  %field = getelementptr i64, ptr %p, i64 %i
  %value = load i64, ptr %field
  ret i64 %value
invalid:
  call void @abort()
  unreachable
}
define internal i64 @dp_code(i64 %x) alwaysinline {
  %v = call i64 @dp_slot(i64 %x,i64 31,i64 2)
  ret i64 %v
}
define internal i64 @dp_symbol(i64 %x) alwaysinline {
  %v = call i64 @dp_slot(i64 %x,i64 6,i64 1)
  ret i64 %v
}
define internal i64 @dp_first(i64 %x) alwaysinline {
  %p = call ptr @dp_base(i64 %x,i64 3)
  %v = load i64, ptr %p
  ret i64 %v
}
define internal i64 @dp_rest(i64 %x) alwaysinline {
  %p = call ptr @dp_base(i64 %x,i64 3)
  %q = getelementptr i64, ptr %p, i64 1
  %v = load i64, ptr %q
  ret i64 %v
}
define internal i64 @dp_set_first(i64 %x, i64 %v) alwaysinline {
  %p = call ptr @dp_base(i64 %x,i64 3)
  store i64 %v, ptr %p
  ret i64 %v
}
define internal i64 @dp_set_rest(i64 %x, i64 %v) alwaysinline {
  %p = call ptr @dp_base(i64 %x,i64 3)
  %q = getelementptr i64, ptr %p, i64 1
  store i64 %v, ptr %q
  ret i64 %v
}
