// Range validation for fixed-width UTF-8 records. For each byte the
// unsigned difference from its lower bound must not exceed its span.
// The caller ensures loads stay within the input, including the last one.
.text
.p2align 2
.private_extern _lp_json_check_columns
_lp_json_check_columns:
ldp q16,q17,[x3]
ldp q20,q21,[x3,#64]
movi v24.16b,#0
movi v25.16b,#0
cmp x1,#32
b.hi Lwide
Lnarrow:
ldp q0,q1,[x0]
add x0,x0,x1
sub v4.16b,v0.16b,v16.16b
sub v5.16b,v1.16b,v17.16b
cmhi v4.16b,v4.16b,v20.16b
cmhi v5.16b,v5.16b,v21.16b
orr v24.16b,v24.16b,v4.16b
orr v25.16b,v25.16b,v5.16b
sub x2,x2,#1
cbnz x2,Lnarrow
b Lreduce
Lwide:
ldp q18,q19,[x3,#32]
ldp q22,q23,[x3,#96]
movi v26.16b,#0
movi v27.16b,#0
Lfull:
ldp q0,q1,[x0]
ldp q2,q3,[x0,#32]
add x0,x0,x1
sub v4.16b,v0.16b,v16.16b
sub v5.16b,v1.16b,v17.16b
sub v6.16b,v2.16b,v18.16b
sub v7.16b,v3.16b,v19.16b
cmhi v4.16b,v4.16b,v20.16b
cmhi v5.16b,v5.16b,v21.16b
cmhi v6.16b,v6.16b,v22.16b
cmhi v7.16b,v7.16b,v23.16b
orr v24.16b,v24.16b,v4.16b
orr v25.16b,v25.16b,v5.16b
orr v26.16b,v26.16b,v6.16b
orr v27.16b,v27.16b,v7.16b
sub x2,x2,#1
cbnz x2,Lfull
orr v24.16b,v24.16b,v26.16b
orr v25.16b,v25.16b,v27.16b
Lreduce:
orr v24.16b,v24.16b,v25.16b
umaxv b24,v24.16b
fmov x0,d24
ret

// Copy variable bytes into the decoded string layout. Out-of-range
// selectors preserve the original length prefixes and terminators.
.private_extern _lp_json_gather
_lp_json_gather:
ldp q16,q17,[x3]
ldp q20,q21,[x4]
cmp x1,#32
b.hi Llarge
cmp x5,#32
b.hi Llarge
Lsmall:
ldp q0,q1,[x0]
orr v4.16b,v20.16b,v20.16b
orr v5.16b,v21.16b,v21.16b
tbx v4.16b, { v0.16b, v1.16b }, v16.16b
tbx v5.16b, { v0.16b, v1.16b }, v17.16b
stp q4,q5,[x4]
add x0,x0,x1
add x4,x4,x5
sub x2,x2,#1
cbnz x2,Lsmall
ret
Llarge:
ldp q18,q19,[x3,#32]
ldp q22,q23,[x4,#32]
Lfour:
ldp q0,q1,[x0]
ldp q2,q3,[x0,#32]
orr v4.16b,v20.16b,v20.16b
orr v5.16b,v21.16b,v21.16b
orr v6.16b,v22.16b,v22.16b
orr v7.16b,v23.16b,v23.16b
tbx v4.16b, { v0.16b, v1.16b, v2.16b, v3.16b }, v16.16b
tbx v5.16b, { v0.16b, v1.16b, v2.16b, v3.16b }, v17.16b
tbx v6.16b, { v0.16b, v1.16b, v2.16b, v3.16b }, v18.16b
tbx v7.16b, { v0.16b, v1.16b, v2.16b, v3.16b }, v19.16b
stp q4,q5,[x4]
stp q6,q7,[x4,#32]
add x0,x0,x1
add x4,x4,x5
sub x2,x2,#1
cbnz x2,Lfour
ret

// Shift the two parts of a validated index by independent offsets.
// x0 is the original index, x1 the first triple after the sample,
// x2/x3 the entry counts before and after the variable token, x4
// an optional numeric tape slot, x5 the byte stride, x6 the row count.
.private_extern _lp_json_store_rows
_lp_json_store_rows:
mov x7,#2
add x8,x2,x3
lsl x8,x8,x7
add x8,x0,x8
Lrows:
ldr w9,[x1]
ldr w10,[x1,#4]
cbz x4,Lindex
ldr w11,[x1,#8]
add x4,x4,x5
str x11,[x4]
Lindex:
add x1,x1,#12
mov x7,x0
mov x11,x2
mov x12,x9
mov x13,#2
Lpiece:
dup v16.4s,w12
cmp x11,#8
b.lo Lrebase4
Lrebase8:
ldp q0,q1,[x7]
add v0.4s,v0.4s,v16.4s
add v1.4s,v1.4s,v16.4s
stp q0,q1,[x8]
add x7,x7,#32
add x8,x8,#32
sub x11,x11,#8
cmp x11,#8
b.hs Lrebase8
Lrebase4:
tbz x11,#2,Lrebase2
ldr q0,[x7]
add v0.4s,v0.4s,v16.4s
str q0,[x8]
add x7,x7,#16
add x8,x8,#16
Lrebase2:
tbz x11,#1,Lrebase1
// Every final index lies in a document of at most 64 MiB.
// Neither unsigned 32-bit addition can carry into the other.
fmov x14,d16
ldr x15,[x7],#8
add x15,x15,x14
str x15,[x8],#8
Lrebase1:
tbz x11,#0,Lrowend
ldr w14,[x7],#4
add x14,x14,x12
str w14,[x8],#4
Lrowend:
mov x11,x3
mov x12,x10
sub x13,x13,#1
cbnz x13,Lpiece
sub x6,x6,#1
cbnz x6,Lrows
ret

// The caller proves 32 <= prefix < 1024 and a nonempty suffix.
// Keep the running mismatch bits until the final row. Records are
// scratch until that check passes. The last pair overlaps the prefix
// but cannot read any part of the number.
.private_extern _lp_json_measure
_lp_json_measure:
ldp x4,x5,[x2]
ldp x6,x7,[x2,#16]
ldr x8,[x2,#32]
add x8,x0,x8
sub x5,x8,x6
add x1,x0,x1
sub x1,x1,#1
add x0,x0,#1
sub x2,x1,x6
mov x9,x0
mov x16,#10
mov x17,#0
movi v16.16b,#0
movi v17.16b,#0
Lmeasure:
add x11,x9,x4
cmp x11,x2
b.hs Linvalid
sub x10,x9,x0
str w10,[x3]
mov x12,x9
mov x13,x0
sub x14,x11,#32
Lprefix:
ldp q0,q1,[x12],#32
ldp q2,q3,[x13],#32
eor v0.16b,v0.16b,v2.16b
eor v1.16b,v1.16b,v3.16b
orr v16.16b,v16.16b,v0.16b
orr v17.16b,v17.16b,v1.16b
cmp x12,x14
b.lo Lprefix
add x13,x0,x4
ldp q0,q1,[x14]
ldp q2,q3,[x13,#-32]
eor v0.16b,v0.16b,v2.16b
eor v1.16b,v1.16b,v3.16b
orr v16.16b,v16.16b,v0.16b
orr v17.16b,v17.16b,v1.16b
ldrb w13,[x11]
sub x13,x13,#48
cmp x13,#9
b.hi Linvalid
add x15,x11,#9
add x11,x11,#1
cbz x13,Lsuffix
Ldigits:
cmp x11,x2
b.hs Lsuffix
ldrb w14,[x11]
sub x14,x14,#48
cmp x14,#9
b.hi Lsuffix
cmp x11,x15
b.hs Linvalid
mul x13,x13,x16
add x13,x13,x14
add x11,x11,#1
b Ldigits
Lsuffix:
add x12,x11,x6
sub x15,x12,x8
str w15,[x3,#4]
str w13,[x3,#8]
add x3,x3,#12
add x17,x17,#1
mov x14,x5
mov x9,x12
cmp x12,x1
b.eq Lcompare
add x9,x12,x7
cmp x9,x1
b.hs Linvalid
Lcompare:
ldrb w10,[x11]
ldrb w13,[x14]
cmp x10,x13
b.ne Linvalid
add x11,x11,#1
add x14,x14,#1
cmp x11,x9
b.lo Lcompare
cmp x9,x1
b.lo Lmeasure
orr v16.16b,v16.16b,v17.16b
umaxv b0,v16.16b
fmov x3,d0
cbnz x3,Linvalid
mov x0,x17
ret
Linvalid:
mov x0,#0
ret

// The temporary triples live at the start of the destination. Expand
// them backwards: each completed row contains at least 32 bytes and
// never overlaps the unread 12-byte records. Both overlapping vector
// writes are wholly inside the current row. Its prefix fills the gap.
.private_extern _lp_json_compact_rows
_lp_json_compact_rows:
add x8,x0,x3
mov x9,#12
mul x9,x9,x4
add x9,x0,x9
add x10,x2,x6
add x11,x10,x7
sub x11,x11,#16
ldr q2,[x11]
sub x10,x10,#32
ldp q0,q1,[x10]
mov x14,#93
LexpandRow:
sub x9,x9,#12
ldr w10,[x9]
ldr w11,[x9,#4]
sub x8,x8,#1
strb w14,[x8]
mov x14,#44
sub x12,x8,#16
str q2,[x12]
sub x8,x8,x7
add x11,x11,x5
sub x13,x11,x10
add x11,x1,x11
sub x11,x11,#16
ldr q3,[x11]
sub x12,x8,#16
str q3,[x12]
sub x8,x8,x13
sub x8,x8,x6
mov x12,x8
mov x11,x2
add x13,x8,x6
sub x13,x13,#32
LputLiteral:
ldp q4,q5,[x11],#32
stp q4,q5,[x12],#32
cmp x12,x13
b.lo LputLiteral
stp q0,q1,[x13]
subs x4,x4,#1
b.ne LexpandRow
mov x1,#91
strb w1,[x0]
ret
