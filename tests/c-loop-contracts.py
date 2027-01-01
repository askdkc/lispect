"""Closed-loop probes with renamed functions and independently varied premises."""
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
UNIT = Path(sys.argv[1]).resolve(strict=True)
NO_TOOLS = {"PATH": "/nonexistent"}
CASES = ROOT/"bench/native/c-family"
MANIFEST = json.loads((CASES/"cases.json").read_text())
TRIALS = {v["proof"]: k for k, v in MANIFEST.items() if v["id"] >= 21}


def compile_pair(p, c, flags, language="c", error=None):
    with TemporaryDirectory(prefix="lispect-loop-") as folder:
        work = Path(folder)
        provider, consumer = work/"first.c", work/"second.c"
        provider.write_text(p)
        consumer.write_text(c)
        proc = subprocess.run([UNIT, "--closed-c", work, language, provider, consumer, *flags],
                              text=True, capture_output=True, env=NO_TOOLS, timeout=10)
        if error:
            assert proc.returncode and error in proc.stderr and not (work/"consumer.o").exists(), proc
            return
        assert not proc.returncode and not proc.stderr, proc.stderr
        return [line.split() for line in proc.stdout.splitlines()]


def sources(rule):
    text = (CASES/(TRIALS[rule]+".case")).read_text()
    p, c, _ = re.split(r"^// FILE [a-z]+\.c\n", text, flags=re.M)[1:]
    return p, c


def flags(*rules):
    return [a for rule in rules for a in ("--opt-in", rule)]


def integer_loops():
    # Each pair mutates just one premise, including a few cases where
    # executing the perturbed loop need not terminate.
    different = {
        "trailing-count": [("c<64", "c<62"), ("==0", "!=0"), ("++c", "c+=2"), ("c=0", "c=1")],
        "half-sum": [("x>>=1", "x>>=3"), ("z+=x", "z+=x+1"), ("z=0", "z=1"), ("while(x)", "while(x>1)")],
        "ceil-power": [("y<<=1", "y<<=3"), ("y!=0", "y!=1"), ("y<x", "y<=x"), ("y=1", "y=2")],
        "shift-product": [("b&1", "b&3"), ("a<<=1", "a<<=2"), ("b>>=1", "b>>=2"), ("z+=a", "z+=b")],
        "repeat-rotate": [(">>63", ">>62"), ("(x<<1)", "(x<<2)"), ("n--", "--n"), ("return x", "return x+n")],
        "shift-xor": [("x<<1", "x>>1"), ("n--", "--n"), ("^=", "|="), ("x<<1", "x<<n")],
        "repeat-square": [("x*=x", "x*=n"), ("x*=x", "x*=x+2"), ("n--", "--n"), ("return x", "return n")],
        "saturating-step": [("x+=step", "x+=1"), ("x>", "x>="), ("-step", "-n"), ("n--", "--n")],
        "repeated-quotient": [("!d", "!x"), ("x/=d", "x/=n"), ("n--", "--n"), ("!d)return x", "!d)return 7")],
        "ring-advance": [("x>=m", "x>m"), ("!m", "!x"), ("++x==m", "++x==n"), ("x=0", "x=2")],
        "range-xor": [("z^=i", "z^=i+1"), ("i<hi", "i<=hi"), ("i++", "i+=2"), ("i=lo", "i=lo+1")],
        "count-multiples": [("!d", "!lo"), ("%d==0", "%d==1"), ("i++", "i+=2"), ("!d)return 0", "!d)return 1")],
        "masked-sum": [("i&mask", "i^mask"), ("n=0", "n=7"), ("i++", "i+=2"), ("i<hi", "i<=hi")],
        "subset-count": [("==mask", "!=mask"), ("==mask", "==hi"), ("n=0", "n=7"), ("i++", "i+=2")],
        "fibonacci-doubling": [("b=1", "b=2"), ("a=b", "a=t"), ("a+b", "a-b"), ("i++", "i+=2")],
        "affine-sum": [("x*m+c", "x*m^c"), ("s+=x", "s^=x"), ("s=0", "s=1"), ("i++", "i+=2")],
        "abs-interval-sum": [("i>=p", "i<=p"), ("i-p", "i-p+1"), ("p-i", "p-i-1"),
                             ("s+=", "s^="), ("i<hi", "i<=hi"), ("++i", "i+=2"),
                             ("p-i", "p-lo"), ("i>=p", "i>=hi")],
        "divisor-pair-count": [("uint32_t n", "uint64_t n"), ("==0", "==1"),
                               ("i<=n", "i<n"), ("++i", "i+=2"), ("i=1", "i=2"),
                               ("n%i", "n%(i+1)"), ("s+=", "s^=")],
    }
    body, expected = [], {}
    for index, (rule, variants) in enumerate(different.items()):
        text, _ = sources(rule)
        original = next(s for s in text.splitlines() if s.startswith("uint"))
        symbol = original.split("(", 1)[0].split()[-1]
        form = re.sub(r"\b"+symbol+r"\b", "example", original)
        body.append(form.replace("example", f"match{index}"))
        expected[f"@match{index}"] = rule
        for j, (old, new) in enumerate(variants):
            assert old in form, (rule, old)
            body.append(form.replace("example", f"other{index}_{j}").replace(old, new, 1))
    for lang in ("c", "cpp"):
        p = "\n".join(body)
        if lang == "cpp":
            p = 'extern "C" {\n' + p + '\n}'
        args = ["#include <stdint.h>\n"+p, "int helper(void){return 0;}"]
        found = compile_pair(*args, flags(*different), lang)
        assert {k: v for k, v in found if v in different} == expected, found
        original = compile_pair(*args, [], lang)
        assert not any(row[1] in different for row in original)
    print(len(different), "renamed positive loops and", sum(map(len, different.values())),
          "changed premises per language")


def memory():
    # Vary both sides of the closed link. Never share an authorization
    # just because a provider has the expected name or signature.
    mutations = {
        "rolling-hash": [(0, "seed*a+p[i]", "seed*a+p[i+1]"), (0, "i++", "i+=2"),
                         (0, "const uint8_t", "const volatile uint8_t"), (0, "+p[i]", "+p[i]+p[i]")],
        "pointer-identity": [(0, "return p;", "return p+1;"), (0, "return p;", "*p+=1;return p;"),
                             (1, "same_pointer(p+i)", "same_pointer(p+i+1)")],
        "varying-load": [(0, "return *p;", "return p[1];"), (0, "const uint32_t", "const volatile uint32_t"),
                         (1, "load_slot(p+i)", "load_slot(p+i+1)")],
        "scalar-map": [(0, "33u+7u", "33u^7u"), (0, "33u+7u", "33u+x"), (1, "transform(p[i])", "transform(p[i+1])")],
        "fp64-map": [(0, "x+1.0", "x-1.0"), (1, "R d", "d"), (1, "s[i]", "s[i+1]")],
        "block-copy": [(0, "R d", "d"), (1, "R d", "d"), (1, "s+i*32,32", "s+i*32,31"),
                       (1, "s+i*32,32", "s+i*16,32"), (0, "d[i]=s[i]", "d[i]=s[i]+1")],
        "block-fill": [(0, "d,c,32", "d,c,16"), (1, "d+i*32", "d+i*64"), (0, "d,c,32", "d,0,32")],
        "volatile-series": [(0, "*p=x;return 7", "*p=x+1;return 7"), (0, "*p=x;return 7", "*p=x;return x"),
                            (1, "p+i,i)*i", "p+i,i+1)*i"), (1, "p+i,i)*i", "p+i,i)*(i+1)")],
        "periodic-byte-sum": [(0, "i&15", "i&14"), (0, "i&15", "(i&15)+1"), (0, "++i", "i+=2")],
        "absorbing-byte-and": [(0, "z=255", "z=127"), (0, "p[i]", "p[i+1]"),
                               (0, "++i", "i+=2"), (0, "z&=", "z^="),
                               (0, "const uint8_t", "const volatile uint8_t"),
                               (0, "z&=p[i]", "z&=p[i]&p[i]")],
        "prefix-total": [(0, "j<=i", "j<i"), (0, "i<n", "i<=n"), (0, "j=0", "j=1"),
                         (0, "i++", "i+=2"), (0, "j++", "j+=2"), (0, "s+=", "s^="),
                         (0, "p[j]", "p[i]"), (0, "p[j]", "p[j]+p[j]"),
                         (0, "const uint64_t", "const volatile uint64_t")],
    }
    tested = 0
    for rule, cases in mutations.items():
        pair = sources(rule)
        rows = compile_pair(*pair, flags(rule, rule))
        assert [r[1] for r in rows] == [rule], (rule, rows)
        for side, old, new in cases:
            changed = list(pair)
            assert old in pair[side], (rule, old)
            changed[side] = pair[side].replace(old, new, 1)
            report = compile_pair(*changed, flags(rule))
            assert not any(r[1] == rule for r in report), (rule, old, new, report)
            tested += 1
    print("memory and effect summaries", len(mutations), "positive,", tested, "mutations rejected")


def options():
    p, c = sources("rolling-hash")
    assert not compile_pair(p, c, ["--disable-rule", "rolling-hash"])
    for args in [flags("missing"), flags("rolling-hash")+["--disable-rule", "rolling-hash"],
                 ["--disable-rule", "rolling-hash"]+flags("rolling-hash")]:
        compile_pair(p, c, args, error="E_USAGE")
    for code in ("int bad(unsigned *x) {return *x++;}",
                 "double bad(double x) {return x+1;}",
                 "double bad(double x) {return x+1.0f;}",
                 "void bad(volatile unsigned char*p){__builtin_memset(p,1,4);}"):
        compile_pair(code, c, [], error="C:")
    print("closed rule selection and rejected front-end assumptions")


def mixed_abi():
    # Floating-point and integer arguments have distinct register banks.
    # Keep both the normal backend and the caller's actual ABI in the test.
    rules = ("periodic-byte-sum", "absorbing-byte-and", "rolling-hash", "prefix-total")
    functions = []
    for rule in rules:
        first = next(line for line in sources(rule)[0].splitlines() if line.startswith("uint64_t "))
        changed = first.replace("(", "(double pad,", 1)
        assert changed != first
        functions.append(changed)
    with TemporaryDirectory(prefix="lispect-mixed-") as folder:
        work = Path(folder)
        provider, consumer, driver = work/"provider.c", work/"consumer.c", work/"main.c"
        provider.write_text('#include <stdint.h>\n#ifdef __cplusplus\nextern "C" {\n#endif\n' +
                            "\n".join(functions) + '\n#ifdef __cplusplus\n}\n#endif\n')
        consumer.write_text("int helper(void){return 0;}\n")
        driver.write_text("""#include <assert.h>
#include <stdint.h>
uint64_t sum_period(double,const uint8_t*,uint64_t);
uint64_t meet_bytes(double,const uint8_t*,uint64_t);
uint64_t rolling(double,const uint8_t*,uint64_t,uint64_t,uint64_t);
uint64_t prefix_total(double,const uint64_t*,uint64_t);
int main(void) {
  uint8_t p[257];
  uint64_t q[257], seed = 443;
  for (unsigned i=0; i<257; i++) {
    seed = seed * 6364136223846793005ULL + 1;
    q[i] = seed;
    p[i] = (seed >> 32) | 1;
  }
  uint64_t period = 0, meet = 255, hash = seed, total = 0, sum = 0;
  for (unsigned n=0; n<=257; n++) {
    assert(sum_period(1.5,p,n) == period && meet_bytes(1.5,p,n) == meet);
    assert(rolling(1.5,p,n,37,seed) == hash && prefix_total(1.5,q,n) == total);
    if (n<257) {
      period += p[n&15];
      meet &= p[n];
      hash = hash * 37 + p[n];
      sum += q[n];
      total += sum;
    }
  }
}
""")
        for language in ("c", "cpp"):
            stage = work/language
            stage.mkdir()
            log = subprocess.check_output([UNIT, "--closed-c", stage, language, provider, consumer,
                                           *flags(*rules)], env=NO_TOOLS, text=True)
            assert not log.strip(), (language, log)
            exe = stage/"check"
            subprocess.run(["clang", "-O2", driver, stage/"provider.o", stage/"consumer.o",
                            "-o", exe], check=True)
            subprocess.run([exe], check=True, timeout=5)
    print("Eight mixed ABI signatures passed all 258 lengths through the normal backend")


def fp_contract():
    p, c = sources("fp64-map")
    with TemporaryDirectory(prefix="lispect-rounding-") as folder:
        work = Path(folder)
        for language in ("c", "cpp"):
            stage = work/language
            stage.mkdir()
            a, b = stage/"p.c", stage/"c.c"
            a.write_text(p)
            b.write_text(c)
            log = subprocess.check_output([UNIT, "--closed-c", stage, language, a, b,
                                           *flags("fp64-map")], env=NO_TOOLS, text=True)
            assert log.split() == ["@float_map", "fp64-map", "@affine_float"]
            exe = stage/"check"
            subprocess.run(["clang", "-O2", "-frounding-math", "-ffp-contract=off",
                            ROOT/"tests/c-rounding.c", stage/"provider.o", stage/"consumer.o",
                            "-o", exe], check=True)
            subprocess.run([exe], check=True, timeout=10)
    print("fp64 values and exception flags across four rounding modes in both languages")


if __name__ == "__main__":
    for task in (integer_loops, memory, options, mixed_abi, fp_contract):
        if len(sys.argv) == 2 or task.__name__ in sys.argv[2:]:
            task()
