"""Exercise the opt-in ARM64 scalar, branch and loop lowering independently."""
import ctypes as ct
import itertools
import json
import operator
from pathlib import Path
import random
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
UNIT = Path(sys.argv[1]).resolve()
ENV = {"PATH": "/nonexistent"}
NATIVE = runpy.run_path(str(ROOT / "tools/native-unit.py"))
TEXT = runpy.run_path(str(ROOT / "tests/emacs-asm.py"))["text"]
SELECT = "arm64.conditional-update"
LATCH = "arm64.loop-latch"
MOVE = "arm64.register-forward"
RULES = (SELECT, LATCH, MOVE)


def checked(source):
    packet = subprocess.check_output([UNIT, "--import-checked"], input=source.encode(), env=ENV)
    return NATIVE["checked_module"](source, Path("branch.ll"), packet)[0]


def emit(folder, key, lir, chosen=(), disabled=(), observe=True):
    obj, report = folder / (key + ".o"), folder / (key + ".json")
    args = [UNIT, "--unit", "-", obj]
    for rule in chosen:
        args += ["--opt-in", rule]
    for rule in disabled:
        args += ["--disable-rule", rule]
    if observe:
        args += ["--opt-report", report]
    result = subprocess.run(args, env=ENV, input=lir, capture_output=True)
    assert result.returncode == 0, result.stderr
    rows = json.loads(report.read_text())["regions"] if observe else []
    return obj, [r for r in rows if r["rule"] in RULES]


def diamond(name, bits=64, op="add", low=29, high=31):
    second = "" if high is None else f"""
more:
  %b = icmp eq i{bits} %x, {high}
  br i1 %b, label %yes, label %no"""
    return f"""define i{bits} @{name}(i{bits} %x, i{bits} %base, i{bits} %inc) {{
entry:
  %a = icmp eq i{bits} %x, {low}
  br i1 %a, label %yes, label %{('more' if second else 'no')}{second}
yes:
  %v = {op} i{bits} %base, %inc
  br label %join
no:
  br label %join
join:
  %answer = phi i{bits} [ %v, %yes ], [ %base, %no ]
  ret i{bits} %answer
}}
"""


def library(folder, name, obj):
    lib = folder/(name + ".dylib")
    subprocess.run(["clang", "-dynamiclib", obj, "-o", lib], check=True)
    return ct.CDLL(str(lib))


def two_points(folder):
    ops = {"add": operator.add, "sub": operator.sub, "or": operator.or_, "xor": operator.xor}
    sources, targets = [], []
    for bits in (32, 64):
        for k in range(bits):
            low = (0, 1, 285, 4095)[k % 4]
            high = low + (1 << k)
            if high >= 1 << (bits-1):
                high -= 1 << bits
            for lhs, rhs in ((low, high), (high, low)):
                name = "dispatch_" + str(len(sources))
                op = list(ops)[(k//2 + len(sources)) % 4]
                sources.append(diamond(name, bits, op, lhs, rhs))
                targets.append((name, bits, op, low, high))
        for op in ops:
            name = "scalar_" + str(len(sources))
            sources.append(diamond(name, bits, op, 0, None))
            targets.append((name, bits, op, 0, 0))
    ir = checked("".join(sources))
    obj, rows = emit(folder, "pairs", ir, [SELECT])
    plain, _ = emit(folder, "no-log", ir, [SELECT], observe=False)
    assert obj.read_bytes() == plain.read_bytes()
    assert len(rows) == len(targets) and all(r["authorized"] for r in rows), len(rows)
    lib = library(folder, "pairs", obj)
    rng, total = random.Random(443), 0
    for name, bits, op, low, high in targets:
        fn = getattr(lib, name)
        ty = ct.c_uint64 if bits == 64 else ct.c_uint32
        fn.argtypes, fn.restype = [ty]*3, ty
        mask = (1 << bits) - 1
        inputs = [0, -1, 1 << (bits-1), (1 << (bits-1))-1]
        inputs += [point + delta for point in (low, high) for delta in (-2, -1, 0, 1, 2)]
        inputs += [rng.getrandbits(bits) for _ in range(128)]
        for i, x in enumerate(inputs):
            a = rng.getrandbits(bits) if i % 2 else mask
            b = rng.getrandbits(bits) if i % 3 else 1 << (bits-1)
            expected = ops[op](a, b) & mask if x & mask in (low, high & mask) else a
            assert fn(x, a, b) == expected, (name, x, a, b)
            total += 1
    print(f"{len(targets)} W/X dispatches, {total} values, identical objects with reporting")


def rejection(folder):
    src = diamond("retain")
    cases = [
        src.replace("%x, 31", "%inc, 31"),
        src.replace("%x, 31", "%x, 32"),
        src.replace("add i64", "add nuw i64"),
        src.replace("add i64", "add nsw i64"),
        src.replace("add i64", "udiv i64"),
        src.replace("add i64", "and i64"),
        src.replace("[ %base, %no ]", "[ %inc, %no ]"),
        src.replace("eq i64 %x, 31", "ne i64 %x, 31"),
        src.replace("no:\n", "no:\n  call void @notify()\n") + "declare void @notify()\n",
        src.replace("%inc) {", "%inc, ptr %p) {").replace(
            "yes:\n", "yes:\n  store volatile i64 %x, ptr %p, align 1\n"),
        src.replace("%inc) {", "%inc, ptr %p) {").replace(
            "yes:\n", "yes:\n  %test = load volatile i64, ptr %p, align 1\n"),
        src.replace("entry:\n", "entry:\n  %other = icmp eq i64 %base, 0\n"
                    "  br i1 %other, label %yes, label %start\nstart:\n"),
    ]
    for i, text in enumerate(cases):
        assert text != src
        lir = checked(text)
        original, _ = emit(folder, f"control{i}", lir, observe=False)
        candidate, rows = emit(folder, f"retain{i}", lir, [SELECT])
        assert rows and all(not row["authorized"] for row in rows), (i, rows)
        assert original.read_bytes() == candidate.read_bytes()
    for flags in (["--opt-in", SELECT, "--disable-rule", SELECT], ["--opt-in", "arm64.unknown"]):
        path = folder/"invalid.o"
        r = subprocess.run([UNIT, "--unit", "-", path, *flags], input=checked(src), env=ENV, capture_output=True)
        assert r.returncode > 0 and b"E_USAGE" in r.stderr and not path.exists()
    print(f"{len(cases)} nonmatches preserved, two invalid options rejected")


def streams():
    rng = random.Random(4420)
    mask = (1 << 64) - 1
    for size in [0, 1, 2, 7, 64, 256, 4096] + [rng.randrange(640) for _ in range(128)]:
        offsets = rng.getrandbits(64), rng.getrandbits(64)
        src, expected = [], []
        for i in range(size):
            tag = (i % 256) if size >= 256 else rng.choice(b'"{[lmutd]}')
            value = (tag << 56) | rng.getrandbits(56)
            delta = offsets[0] if tag == 34 else offsets[1] if tag in b"{}[]" else 0
            src.append(value)
            expected.append((value+delta) & mask)
            if tag in b"lud":
                payload = (rng.choice(b'"{}[]lud') << 56) | rng.getrandbits(56)
                src.append(payload)
                expected.append(payload)
        yield src, expected, offsets


def run_streams(lib):
    fn, word = lib.relocate_items, ct.c_uint64
    fn.argtypes, fn.restype = (ct.c_void_p, ct.c_void_p, word, word, word), None
    n = 0
    for src, expected, offsets in streams():
        array = word * (len(src)+1)
        data, dst = array(*src, 443), array()
        dst[-1] = 713
        fn(data, dst, len(src), *offsets)
        assert list(data) == src + [443] and list(dst) == expected + [713]
        fn(data, data, len(src), *offsets)
        assert list(data) == expected + [443]
        n += 2
    return n


def native_frontend(folder):
    total = 0
    for ext in ("c", "cpp"):
        source = folder / f"stream.{ext}"
        source.write_bytes((ROOT / "bench/native/conditional.c").read_bytes())

        def direct(key, *args):
            stage = folder / (ext + key)
            stage.mkdir()
            subprocess.run([UNIT, "--compile-c", stage, source, "--no-clang", *args], env=ENV, check=True)
            return stage/"program"

        lir = direct("source", "--emit-ir").read_bytes()
        sizes = []
        for k, enabled in enumerate(itertools.product((False, True), repeat=3)):
            rules = [r for r, active in zip(RULES, enabled) if active]
            chosen = list(itertools.chain.from_iterable(("--opt-in", r) for r in rules))
            obj = direct(str(k), "-c", *chosen)
            observed, rows = emit(folder, f"ir-{ext}-{k}", lir, rules)
            assert observed.read_bytes() == obj.read_bytes()
            assert {r["rule"] for r in rows if r["authorized"]} == set(rules)
            assert all(r["emitted"] and r["executed"] == "unknown" for r in rows)
            sizes.append(len(TEXT(obj)[0]))
            total += run_streams(library(folder, f"stream-{ext}-{k}", observed))
        assert sizes[-1] < sizes[0]
        print(ext, "instruction counts", sizes)
    print(f"16 direct C/C++ configurations, {total} disjoint and in-place comparisons")


def main():
    with TemporaryDirectory(prefix="lispect-conditional-") as temp:
        folder = Path(temp)
        ir = checked(diamond("changed"))
        base, _ = emit(folder, "base", ir, observe=False)
        off, _ = emit(folder, "disabled", ir, disabled=RULES)
        assert off.read_bytes() == base.read_bytes()
        on, rows = emit(folder, "on", ir, [SELECT, SELECT])
        assert any(r["authorized"] and r["selected"] == "test-csel" for r in rows), rows
        assert len(TEXT(on)[0]) < len(TEXT(base)[0])
        two_points(folder)
        rejection(folder)
        native_frontend(folder)


if __name__ == "__main__":
    main()
