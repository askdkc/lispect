"""Prove equivalent byte reductions select SIMD, and reject unsafe matches."""
from pathlib import Path
import os
import re
import subprocess
import sys
import tempfile

cli = Path(sys.argv[1]).resolve()
positive = {
    "square_plain": ("a[i]*a[i]", "umull"),
    "square_temp": ("{ int x=a[i]; r+=x*x; }", "umull"),
    "square_unsigned": ("(unsigned int)a[i]*(unsigned int)a[i]", "umull"),
    "square_wide": ("(u64)a[i]*(u64)a[i]", "umull"),
    "abs_repeat": ("a[i]>b[i]?a[i]-b[i]:b[i]-a[i]", "uabd"),
    "abs_temp": ("{ int x=a[i]; int y=b[i]; r+=x>y?x-y:y-x; }", "uabd"),
    "abs_less": ("a[i]<b[i]?b[i]-a[i]:a[i]-b[i]", "uabd"),
    "abs_mixed": ("{ int x=a[i]; r+=x>=b[i]?x-b[i]:b[i]-x; }", "uabd"),
}
negative = {
    "square_neighbor": "a[i]*a[i+1]",
    "square_signed": "(signed char)a[i]*(signed char)a[i]",
    "abs_wrong_index": "a[i]>b[i]?a[i]-b[i+1]:b[i]-a[i]",
    "abs_wrong_sign": "a[i]>b[i]?b[i]-a[i]:a[i]-b[i]",
    "abs_write": "{ int x=a[i]; int y=b[i]; if(x>y) { a[i]=0; r+=a[i]-y; } else { r+=y-x; } }",
}
functions = {**{k: v[0] for k, v in positive.items()}, **negative}
header = "typedef unsigned char u8; typedef unsigned long u64;\n"

def signature(name):
    ptr = "u8" if name == "abs_write" else "const u8"
    return f"u64 {name}({ptr} *a," + ("const u8 *b," if name.startswith("abs_") else "") + "u64 n)"

def body(expr):
    return expr if expr.startswith("{") else f"r+=({expr});"

src = header + "\n".join(signature(n)+" { u64 r=0; for(u64 i=0;i<n;i++) "+body(e)+" return r; }" for n,e in functions.items())
# Compile an independent reference from the identical source, with distinct names.
ref = src
for name in functions:
    ref = re.sub(r"\b" + name + r"\b", "ref_" + name, ref)

def run(*args):
    subprocess.run(args, check=True)

with tempfile.TemporaryDirectory(prefix="lispect-byte-reduction-", dir=os.environ.get("TMPDIR")) as tmp:
    d = Path(tmp)
    (d / "ref.c").write_text(ref)
    run("clang", "-O0", "-c", d / "ref.c", "-o", d / "ref.o")
    decl = "\n".join(signature(n)+";\n"+signature(n).replace(n+"(","ref_"+n+"(")+";" for n in functions)
    checks = []
    for i,name in enumerate(functions,1):
        args = ",b,n" if name.startswith("abs_") else ",n"
        checks.append(f"  memcpy(copy,a,n+1); memcpy(other,a,n+1); if ({name}(copy{args}) != ref_{name}(other{args}) || memcmp(copy,other,n+1)) return {i};")
    driver = header + decl + '''
#include <stdlib.h>
#include <string.h>
static unsigned char a[131073], b[131073], copy[131073], other[131073];
int main(void) {
 const u64 lengths[] = {0,1,2,3,7,8,15,16,17,31,32,33,63,64,65,255,256,257,1023,16319,16320,16321,32768,65535,65536,66051,66052,131072};
 for (int pattern=0; pattern<4; ++pattern) {
  for (u64 i=0;i<sizeof a;i++) { a[i]=pattern==0?255:pattern==1?((i>>8)&255):pattern==2?0:(i*137+i/31); b[i]=pattern==0?0:pattern==1?(i&255):pattern==2?255:(i*143+i/37); }
  for (u64 j=0;j<sizeof lengths/sizeof lengths[0];j++) {
   u64 n=lengths[j];
''' + '\n'.join(checks) + '''
  }
 }
 // Exhaustively exercise independent byte pairs, including equality and extremes.
 for (u64 x=0;x<256;x++) for(u64 y=0;y<256;y++) {
  a[0]=x; b[0]=y;
  u64 expected=x>y?x-y:y-x;
  if(abs_repeat(a,b,1)!=expected || abs_less(a,b,1)!=expected || abs_mixed(a,b,1)!=expected) return 90;
  if(square_plain(a,1)!=x*x || square_unsigned(a,1)!=x*x || square_temp(a,1)!=x*x) return 91;
 }
 return 0;
}
'''
    (d / "driver.c").write_text(driver)
    run("clang", "-O2", "-c", d / "driver.c", "-o", d / "driver.o")
    for ext in ("c", "cpp"):
        source = d / ("ops."+ext)
        source.write_text(("extern \"C\" {\n"+src+"\n}") if ext=="cpp" else src)
        obj = d / ("ops-"+ext+".o")
        run(cli, "compile", source, "--no-clang", "-c", "-o", obj)
        asm = subprocess.check_output(["otool", "-tv", obj], text=True)
        for name, (_, opcode) in positive.items():
            block = re.split(r"(?m)^_[A-Za-z][A-Za-z0-9_]*:$", asm.split("_"+name+":",1)[1],1)[0]
            assert opcode in block, (ext,name,opcode,block)
        exe=d / ("run-"+ext)
        run("clang",d/"driver.o",d/"ref.o",obj,"-o",exe)
        run(exe)
        print(f"{ext}: {len(positive)} SIMD variants, {len(negative)} negative variants, 4 x 28 lengths and 65,536 byte pairs passed")
