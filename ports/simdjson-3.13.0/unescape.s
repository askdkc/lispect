// The caller supplies a terminating quote and SIMDJSON_PADDING on both
// buffers, exactly as for the original arm64 parse_string entry point.
// Pack each match into four bits. A quote contributes 1111, a backslash
// 1110. The low bit of the first set-bit index distinguishes them.
.text
.p2align 2
.private_extern _lp_json_unescape
_lp_json_unescape:
movi v5.16b,#238
movi v6.16b,#34
movi v7.16b,#92
Lscan:
ldp q0,q1,[x1]
stp q0,q1,[x2]
cmeq v2.16b,v0.16b,v6.16b
cmeq v3.16b,v1.16b,v6.16b
cmeq v4.16b,v0.16b,v7.16b
cmeq v16.16b,v1.16b,v7.16b
bit v2.16b,v5.16b,v4.16b
bit v3.16b,v5.16b,v16.16b
shrn v2.8b,v2.8h,#4
shrn v3.8b,v3.8h,#4
fmov x8,d2
fmov x9,d3
cbnz x8,Lfound
cbnz x9,Lsecond
add x1,x1,#32
add x2,x2,#32
b Lscan
Lsecond:
mov x8,x9
add x1,x1,#16
add x2,x2,#16
Lfound:
rbit x8,x8
clz x8,x8
lsr x9,x8,#2
add x2,x2,x9
tbnz x8,#0,Lescape
mov x0,x2
ret
Lescape:
add x1,x1,x9
ldrb w4,[x1,#1]
cmp x4,#128
b.hs Loriginal
adr x6,Lescapes
ldrb w5,[x6,x4]
cbz x5,Loriginal
strb w5,[x2]
add x1,x1,#2
add x2,x2,#1
b Lscan
Loriginal:
// Unicode, surrogates and errors restart at the current escape. Keep
// the parser and the original allow_replacement argument in X0 and X3.
b __ZNK8simdjson5arm6425dom_parser_implementation12parse_stringEPKhPhb
Lescapes:
// 128 bytes. Nonzero only for double quote, slash, backslash, b, f, n, r, t.
.short 0,0,0,0,0,0,0,0
.short 0,0,0,0,0,0,0,0
.short 0,34,0,0,0,0,0,12032
.short 0,0,0,0,0,0,0,0
.short 0,0,0,0,0,0,0,0
.short 0,0,0,0,0,0,92,0
.short 0,8,0,12,0,0,0,10
.short 0,13,9,0,0,0,0,0
