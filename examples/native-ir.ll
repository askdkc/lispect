declare i64 @adjust(i64)
define i64 @compute(i64 %x, i64 %y, i64 %n) {
entry:
  %buf = alloca i64, align 8
  store i64 %x, ptr %buf, align 8
  %init = load i64, ptr %buf, align 8
  br label %loop
loop:
  %a = phi i64 [ %init, %entry ], [ %b, %next ]
  %b = phi i64 [ %y, %entry ], [ %a, %next ]
  %i = phi i64 [ %n, %entry ], [ %j, %next ]
  %done = icmp sle i64 %i, 0
  br i1 %done, label %exit, label %next
next:
  %j = sub i64 %i, 1
  br label %loop
exit:
  %v = mul i64 %a, 8
  %out = call i64 @adjust(i64 %v)
  ret i64 %out
}
