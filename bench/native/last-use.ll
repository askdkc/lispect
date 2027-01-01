declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)
define i64 @transform(i64 %param) {
entry:
  %a = alloca i64, align 8
  %b = alloca i64, align 8
  %x = add i64 %param, 105
  store i64 %x, ptr %a, align 8
  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %a, i64 8, i1 false)
  %y = load i64, ptr %b, align 8
  %z = xor i64 %y, %param
  ret i64 %z
}
