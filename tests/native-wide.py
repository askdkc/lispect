"""Darwin ARM64 two-register scalar ABI, with a native C caller and callee."""
from pathlib import Path
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory


def module():
    ir = []
    driver = ['''#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
typedef unsigned __int128 U;
typedef uint64_t W;
static W seed = 443;
static W next(void) {
  seed ^= seed << 13;
  seed ^= seed >> 7;
  seed ^= seed << 17;
  return seed;
}
static unsigned tests;
#define CHECK(pred) do { if (!(pred)) { fprintf(stderr, "mismatch at C line %d\\n", __LINE__); exit(1); } tests++; } while (0)
''']
    checks, fixed = [], []
    for width in (65, 96, 127, 128):
        ty, ct = f'i{width}', f'V{width}'
        driver.append(f'typedef unsigned _BitInt({width}) {ct};')
        for n in (0, 1, 5, 6, 7, 8, 9, 10):
            # Make the following parameter observable too. In particular,
            # x7 alone cannot hold a wide value or its high limb.
            base = f'b{width}_{n}'
            params = ', '.join([f'i64 %a{i}' for i in range(n)] + [f'{ty} %x', 'i64 %tail'])
            types = ', '.join(['i64']*n + [ty, 'i64'])
            decl = ', '.join([f'W a{i}' for i in range(n)] + [ct+' x', 'W tail'])
            call = ', '.join([str(i+17) for i in range(n)] + [f'({ct})value', 'salt'])
            ir += [f'declare {ty} @external_{base}({types})',
                   f'define {ty} @pass_{base}({params}) {{', 'entry:',
                   f'  %r = call {ty} @external_{base}({params})', f'  ret {ty} %r', '}',
                   f'define {ty} @take_{base}({params}) {{', 'entry:', f'  ret {ty} %x', '}',
                   f'define i64 @tail_{base}({params}) {{', 'entry:', '  ret i64 %tail', '}']
            driver += [f'extern {ct} pass_{base}({decl});', f'extern {ct} take_{base}({decl});',
                       f'extern W tail_{base}({decl});', f'{ct} external_{base}({decl}) {{']
            driver += [f'  CHECK(a{i} == {i+17});' for i in range(n)]
            driver.append(f'  return x ^ (({ct})tail << 64) ^ tail;\n}}')
            checks += [f'CHECK(take_{base}({call}) == ({ct})value);',
                       f'CHECK(tail_{base}({call}) == salt);',
                       f'CHECK(pass_{base}({call}) == ({ct})(value ^ ((U)salt << 64) ^ salt));']
        for n in (0, 1):
            base = f'var_{width}_{n}'
            ir += [f'declare {ty} @get_{base}(i64, ...)', f'define {ty} @{base}({ty} %x, i64 %t) {{',
                   'entry:', f'  %v = call {ty} (i64, ...) @get_{base}(i64 21, ' +
                   ('i64 22, ' if n else '') + f'{ty} %x, i64 %t)', f'  ret {ty} %v', '}']
            driver += [f'extern {ct} {base}({ct}, W);', f'{ct} get_{base}(W fixed, ...) {{',
                       '  va_list args; va_start(args, fixed); CHECK(fixed == 21);']
            if n:
                driver.append('  CHECK(va_arg(args, W) == 22);')
            driver += [f'  {ct} x = va_arg(args, {ct});', '  W tail = va_arg(args, W); va_end(args);',
                       f'  return x ^ (({ct})tail << 64) ^ tail;', '}']
            checks.append(f'CHECK({base}(({ct})value, salt) == ({ct})(value ^ ((U)salt << 64) ^ salt));')
        # These operations produce or consume both halves before the ABI
        # boundary. Use C _BitInt as an independent fixed-width oracle.
        for op, expr in (("add", "+"), ("sub", "-"), ("mul", "*"), ("and", "&"), ("or", "|"), ("xor", "^")):
            name = f'op_{width}_{op}'
            ir += [f'define {ty} @{name}({ty} %a, {ty} %b) {{', 'entry:',
                   f'  %r = {op} {ty} %a, %b', f'  ret {ty} %r', '}']
            driver.append(f'extern {ct} {name}({ct}, {ct});')
            checks.append(f'CHECK({name}(({ct})value, ({ct})other) == ({ct})(value {expr} other));')
        for op in ("eq", "ne", "ugt", "ult", "uge", "ule", "sgt", "slt", "sge", "sle"):
            name = f'cmp_{width}_{op}'
            expr = {"eq": "==", "ne": "!=", "gt": ">", "lt": "<", "ge": ">=", "le": "<="}[op[-2:]]
            test_ty = f"_BitInt({width})" if op.startswith("s") else ct
            ir += [f'define i1 @{name}({ty} %a, {ty} %b) {{', 'entry:',
                   f'  %r = icmp {op} {ty} %a, %b', '  ret i1 %r', '}']
            driver.append(f'extern _Bool {name}({ct}, {ct});')
            checks.append(f'CHECK({name}(({ct})value, ({ct})other) == (({test_ty})value {expr} ({test_ty})other));')
        for op in ("shl", "lshr", "ashr"):
            for n in sorted({0, 1, 13, 63, 64, min(65, width-1), width-1}):
                name = f'shift_{op}_{n}_{width}'
                ty_in = f"_BitInt({width})" if op == "ashr" else ct
                expr = "<<" if op == "shl" else ">>"
                ir += [f'define {ty} @{name}({ty} %a) {{', 'entry:',
                       f'  %r = {op} {ty} %a, {n}', f'  ret {ty} %r', '}']
                driver.append(f'extern {ct} {name}({ct});')
                checks.append(f'CHECK({name}(({ct})value) == ({ct})((({ty_in})value) {expr} {n}));')
        for op in ("zext", "sext", "trunc"):
            if width == 128:
                continue
            wt, vt = ("i128", ty) if op == "trunc" else (ty, "i128")
            wc, vc = ("U", ct) if op == "trunc" else (ct, "U")
            expr = f'(_BitInt({width}))value' if op == "sext" else f'({wc})value'
            name = f'convert_{op}_{width}'
            ir += [f'define {vt} @{name}({wt} %a) {{', 'entry:',
                   f'  %r = {op} {wt} %a to {vt}', f'  ret {vt} %r', '}']
            driver.append(f'extern {vc} {name}({wc});')
            checks.append(f'CHECK({name}(({wc})value) == ({vc})({expr}));')
        mask = (1 << width) - 1
        for i, val in enumerate([0, 1, -1, -2, 2**63, 2**64-1, 2**64, -(2**64), mask,
                                 -(1 << (width-1)), mask ^ 0x7f00112233445566]):
            name = f'literal_{width}_{i}'
            ir += [f'define {ty} @{name}() {{', 'entry:', f'  ret {ty} {val}', '}']
            driver.append(f'extern {ct} {name}(void);')
            high, low = divmod(val & mask, 1 << 64)
            fixed.append(f'CHECK((U){name}() == (((U)UINT64_C({high}) << 64) | UINT64_C({low})));')
    # A two-word ABI value is not necessarily a 16-byte memory access.
    # Exercise the full range of 9..16 byte loads and stores without padding.
    guards = ['size_t page = (size_t)sysconf(_SC_PAGESIZE);',
              'unsigned char *p = mmap(NULL, page*4, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);',
              'CHECK(p != MAP_FAILED);',
              'CHECK(!mprotect(p, page, PROT_READ | PROT_WRITE));',
              'CHECK(!mprotect(p+page*2, page, PROT_READ | PROT_WRITE));']
    for width in range(65, 129):
        n = (width + 7) // 8
        ir += [f'define i{width} @copy_{width}(ptr %p, ptr %q) {{', 'entry:',
               f'  %v = load i{width}, ptr %p, align 1', f'  store i{width} %v, ptr %q, align 1',
               f'  ret i{width} %v', '}']
        driver.append(f'extern unsigned _BitInt({width}) copy_{width}(void *, void *);')
        guards += ['{ U value = (U)next() << 64; value |= next();',
                   f'  value >>= {128-width}; memcpy(p+page-{n}, &value, {n});',
                   f'  CHECK(copy_{width}(p+page-{n}, p+3*page-{n}) == value);',
                   f'  CHECK(!memcmp(&value, p+3*page-{n}, {n})); }}']
    guards.append('CHECK(!munmap(p, page*4));')
    driver += ['int main(void) {', *fixed, *guards, 'for (unsigned i=0; i<4096; ++i) {',
               '  U value = (U)next() << 64; value |= next(); W salt = next();',
               '  if (i < 128) value = (U)1 << i;', '  else if (i < 256) value = ~((U)1 << (i-128));',
               '  U other = (U)next() << 64; other |= next();',
               '  if (i % 5 == 0) other = value;',
               '  if (i % 5 == 1) other = value ^ ((U)salt << 64);',
               '  if (i % 5 == 2) other = value ^ salt;',
               *checks, '}', 'printf("%u wide integer checks passed\\n", tests);', 'return 0;', '}']
    return '\n'.join(ir)+'\n', '\n'.join(driver)+'\n'


def main():
    harness = runpy.run_path(str(Path(__file__).with_name("native-neon.py")))
    with TemporaryDirectory(prefix='lispect-wide-') as directory:
        folder = Path(directory)
        ir, source = module()
        obj, exe = folder/'wide.o', folder/'driver'
        result = harness['assemble'](ir, obj)
        assert result.returncode == 0, result.stderr
        subprocess.run(['clang', '-O2', '-std=c2x', '-Wall', '-Wextra', '-Werror', '-x', 'c', '-',
                        '-x', 'none', obj, '-o', exe], input=source, text=True, check=True)
        subprocess.run([exe], check=True, timeout=15)
        # Malformed or unsupported widths must not leave a partial object.
        for bits in (65, 96, 127, 128):
            for literal in (1 << bits, -(1 << (bits-1))-1):
                wrong = f'define i{bits} @bad() {{\nentry:\n  ret i{bits} {literal}\n}}\n'
                dest = folder/'invalid.o'
                rejected = harness['assemble'](wrong, dest)
                assert rejected.returncode > 0 and b'wide literal' in rejected.stderr and not dest.exists()


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit('expected lispect-unit')
    main()
