.text
.p2align 2
.private_extern _lp_query_log_active
_lp_query_log_active:
adrp x9,_current_query_logger@PAGE
add x9,x9,_current_query_logger@PAGEOFF
ldr x9,[x9,#16]
adrp x10,_default_query_logger_log@PAGE
add x10,x10,_default_query_logger_log@PAGEOFF
cmp x9,x10
b.ne Lactive
adrp x9,_default_query_logger_output@PAGE
add x9,x9,_default_query_logger_output@PAGEOFF
ldr x9,[x9]
cbnz x9,Lactive
mov x0,#0
ret
Lactive:
mov x0,#1
ret
