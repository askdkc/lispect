.text
.p2align 2
.private_extern _lp_json_apply
_lp_json_apply:
mov x2,x1
mov x1,#0
adrp x3,_lp_json_job@PAGE
add x3,x3,_lp_json_job@PAGEOFF
b _dispatch_apply_f
.private_extern _lp_json_disjoint
_lp_json_disjoint:
sub x9,x0,x1
sub x10,x1,x0
mov x0,#0
cmp x9,x2
b.lo Ldone
cmp x10,x2
cset x0,hs
Ldone:
ret
.private_extern _lp_json_copy
_lp_json_copy:
b _memcpy
.private_extern _lp_json_move
_lp_json_move:
b _memmove
// A raw input may be backed by a previously parsed string.
.private_extern _lp_json_separate
_lp_json_separate:
sub x4,x2,x0
sub x5,x0,x2
mov x0,#0
cmp x4,x1
b.lo Lend
cmp x5,x3
cset x0,hs
Lend:
ret
// Convert offsets into the caller's input coordinate space. The
// destination either precedes the source or occupies a separate buffer.
.private_extern _lp_json_rebase
_lp_json_rebase:
dup v16.4s,w3
cmp x2,#16
b.lo Lrest
Lbatch:
ldp q0,q1,[x1]
ldp q2,q3,[x1,#32]
add x1,x1,#64
add v0.4s,v0.4s,v16.4s
add v1.4s,v1.4s,v16.4s
add v2.4s,v2.4s,v16.4s
add v3.4s,v3.4s,v16.4s
stp q0,q1,[x0]
stp q2,q3,[x0,#32]
add x0,x0,#64
sub x2,x2,#16
cmp x2,#16
b.hs Lbatch
Lrest:
tbz x2,#3,LfourLeft
ldp q0,q1,[x1]
add v0.4s,v0.4s,v16.4s
add v1.4s,v1.4s,v16.4s
stp q0,q1,[x0]
add x1,x1,#32
add x0,x0,#32
sub x2,x2,#8
LfourLeft:
tbz x2,#2,LtwoLeft
ldr q0,[x1]
add v0.4s,v0.4s,v16.4s
str q0,[x0]
add x1,x1,#16
add x0,x0,#16
sub x2,x2,#4
LtwoLeft:
cbz x2,Lreturn
Lscalar:
ldr w4,[x1],#4
add x4,x4,x3
str w4,[x0],#4
sub x2,x2,#1
cbnz x2,Lscalar
Lreturn:
ret
.private_extern _lp_json_compare
_lp_json_compare:
b _memcmp
// Each group holds eight copies of a validated tape fragment. The
// increment vector is zero at numeric payloads, the string stride at
// string entries, and the tape stride at both ends of a container.
.private_extern _lp_json_expand
_lp_json_expand:
cbz x3,Lexpanded
add x4,x0,x2
add x6,x1,x2
Lgroup:
mov x5,x1
Lwords:
ldp q0,q1,[x0]
ldp q2,q3,[x0,#32]
ldp q4,q5,[x5]
ldp q6,q7,[x5,#32]
add v0.2d,v0.2d,v4.2d
add v1.2d,v1.2d,v5.2d
add v2.2d,v2.2d,v6.2d
add v3.2d,v3.2d,v7.2d
stp q0,q1,[x4]
stp q2,q3,[x4,#32]
add x0,x0,#64
add x4,x4,#64
add x5,x5,#64
cmp x5,x6
b.lo Lwords
sub x3,x3,#1
cbnz x3,Lgroup
Lexpanded:
ret
// Sufficient UTF-8 fast path for a sequence of ASCII bytes. At least
// 128 bytes are required. A final overlapping load ends at the exact
// input boundary. A high bit delegates the entire input to the decoder.
.private_extern _lp_json_ascii
_lp_json_ascii:
ldp q0,q1,[x0]
ldp q2,q3,[x0,#32]
ldp q4,q5,[x0,#64]
ldp q6,q7,[x0,#96]
orr v0.16b,v0.16b,v1.16b
orr v2.16b,v2.16b,v3.16b
orr v4.16b,v4.16b,v5.16b
orr v6.16b,v6.16b,v7.16b
orr v0.16b,v0.16b,v2.16b
orr v4.16b,v4.16b,v6.16b
orr v0.16b,v0.16b,v4.16b
umaxv b0,v0.16b
fmov x3,d0
tbnz x3,#7,Lhigh
add x2,x0,x1
sub x2,x2,#128
movi v16.16b,#0
movi v17.16b,#0
movi v18.16b,#0
movi v19.16b,#0
Lascii:
ldp q0,q1,[x0]
ldp q2,q3,[x0,#32]
ldp q4,q5,[x0,#64]
ldp q6,q7,[x0,#96]
orr v0.16b,v0.16b,v1.16b
orr v2.16b,v2.16b,v3.16b
orr v4.16b,v4.16b,v5.16b
orr v6.16b,v6.16b,v7.16b
orr v16.16b,v16.16b,v0.16b
orr v17.16b,v17.16b,v2.16b
orr v18.16b,v18.16b,v4.16b
orr v19.16b,v19.16b,v6.16b
add x0,x0,#128
cmp x0,x2
b.lo Lascii
ldp q0,q1,[x2]
ldp q2,q3,[x2,#32]
ldp q4,q5,[x2,#64]
ldp q6,q7,[x2,#96]
orr v0.16b,v0.16b,v1.16b
orr v2.16b,v2.16b,v3.16b
orr v4.16b,v4.16b,v5.16b
orr v6.16b,v6.16b,v7.16b
orr v16.16b,v16.16b,v0.16b
orr v17.16b,v17.16b,v2.16b
orr v18.16b,v18.16b,v4.16b
orr v19.16b,v19.16b,v6.16b
orr v16.16b,v16.16b,v17.16b
orr v18.16b,v18.16b,v19.16b
orr v16.16b,v16.16b,v18.16b
umaxv b0,v16.16b
fmov x3,d0
cmp x3,#128
cset x0,lo
ret
Lhigh:
mov x0,#0
ret
