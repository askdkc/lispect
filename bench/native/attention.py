"""Check the actual Lispect/MLX binary against 50-digit masked SDPA."""
import argparse
import collections
from decimal import Decimal, getcontext
from functools import lru_cache
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import struct
import subprocess
from tempfile import TemporaryFile
from time import perf_counter_ns

from optimizer_stats import describe, paired

getcontext().prec = 50
ROOT = Path(__file__).resolve().parents[2]
LIMITS = {"f32": (1e-5, 3e-5), "f16": (.002, .002)}
MODES = ("prepared", "compiled", "dense", "window", "mlx-f32", "metal-f32")
# b, query length, key/value length, depth, window, layout, dtype
PROFILE = [(1, 32, 32, 32, 7, 0, "f32"), (1, 129, 129, 32, 32, 1, "f16"),
           (4, 128, 128, 64, 17, 2, "f16"), (1, 512, 512, 64, 32, 1, "f32"),
           (1, 1, 512, 64, 32, 1, "f32"), (4, 1, 512, 64, 64, 0, "f16")]


def fingerprint(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def invoke(exe, args, error=None):
    with TemporaryFile() as out, TemporaryFile() as err:
        start = perf_counter_ns()
        with subprocess.Popen([exe, *map(str, args)], stdout=out, stderr=err, stdin=subprocess.DEVNULL) as p:
            _, status, usage = os.wait4(p.pid, 0)
            p.returncode = os.waitstatus_to_exitcode(status)
        wall = (perf_counter_ns()-start)/1e6
        out.seek(0)
        err.seek(0)
        diagnostics = err.read().decode()
        if error:
            if not p.returncode or error not in diagnostics:
                raise ValueError((args, p.returncode, diagnostics[:300]))
        elif p.returncode or diagnostics:
            raise ValueError((args, p.returncode, diagnostics[:300]))
        return out.read().splitlines(), wall, usage.ru_maxrss


def document(i, n, mode):
    if mode == 0:
        return 0
    if mode == 1:
        return i//(n//3+1)
    if mode == 2:
        return i % 2
    if mode == 3:
        return -(1 << 63) if i < 2 else (1 << 63)-1
    return (i % 2) << 32


@lru_cache(maxsize=1024)
def values(d, seed, row):
    # Integer multiples of 1/64 are exact in both tested tensor types.
    return tuple((443*seed+i*(seed+13)+i*i*7) % 61-30 for i in range(row*d, (row+1)*d))


@lru_cache(maxsize=65536)
def weight(d, scale, q, k, bias):
    score = sum(x*y for x, y in zip(values(d, 1, q), values(d, 2, k)))
    return (Decimal(score) / 4096 / Decimal(scale).sqrt() + Decimal(bias)/16).exp()


def reference(shape, heads=1, key_heads=1):
    b, q, n, d, w, mode, offset, kind, scale, _ = shape
    for plane in range(b*heads):
        key_plane = (plane*key_heads)//heads
        for row in range(q):
            i = row+offset
            weights = collections.defaultdict(Decimal)
            for j in range(n):
                if kind == 1:
                    continue
                if kind != 2 and not (j <= i and i-j < w and document(j, n, mode) == document(i, n, mode)):
                    continue
                # Rows with the same residue have identical integer Q/K/V.
                key = (key_plane*n+j) % 61
                bias = (i+j) % 5 - 2 if kind == 2 else 0
                weights[key] += weight(d, scale, (plane*q+row) % 61, key, bias)
            if not weights:
                yield from [None]*d
                continue
            denominator = sum(weights.values()) * 64
            for k in range(d):
                yield sum(wt * values(d, 3, key)[k] for key, wt in weights.items()) / denominator


def compare(lines, expected, dtype):
    atol, rtol = map(lambda x: Decimal(str(x)), LIMITS[dtype])
    maximum = relative = Decimal(0)
    locations = [None, None]
    stats = collections.Counter(finite_comparisons=0, no_visible_key=0, violations=0, nan=0,
                                inf=0, positive_zero=0, negative_zero=0)
    for j, (bits, answer) in enumerate(zip(lines, expected)):
        size = 2 if dtype == "f16" else 4
        raw = int(bits).to_bytes(size, "little")
        x, = struct.unpack("<e" if size == 2 else "<f", raw)
        if math.isnan(x):
            stats["nan"] += 1
        elif math.isinf(x):
            stats["inf"] += 1
        elif not x:
            stats["negative_zero" if math.copysign(1, x) < 0 else "positive_zero"] += 1
        if answer is None:
            # An all-masked row has no mathematical softmax. Check only
            # preservation of the bytes returned by the installed library.
            stats["no_visible_key"] += 1
            continue
        if not math.isfinite(x):
            stats["violations"] += 1
            continue
        stats["finite_comparisons"] += 1
        diff = abs(Decimal.from_float(x)-answer)
        if diff > maximum:
            maximum, locations[0] = diff, j
        if answer and diff/abs(answer) > relative:
            relative, locations[1] = diff/abs(answer), j
        if diff > atol+rtol*abs(answer):
            stats["violations"] += 1
    return dict(max_abs=float(maximum),
                max_rel_nonzero=float(relative), max_flat_indices=locations, counts=dict(stats),
                sha256=hashlib.sha256(b"\n".join(lines)).hexdigest())


def audit(exe, shape):
    b, q, n, d, w, mode, offset, kind, scale, dtype = shape
    lines, wall, rss = invoke(exe, ["audit", *shape])
    if len(lines) != b*q*d+2:
        raise ValueError(("missing tensor values", shape, len(lines)))
    path = lines[0].decode()
    planned = q == n and w > 0 and offset == 0 and kind == 0 and scale == d
    if path != ("window-mask" if planned else "explicit-mask"):
        raise ValueError(("unexpected mask path", shape, path))
    return dict(args=shape, path=path, elements=b*q*d, bit_mismatches=0,
                compiled_bit_mismatches=int(lines[-1]), process_ms=wall, peak_rss_bytes=rss,
                **compare(lines[1:-1], reference(shape), dtype))


def precise(exe, shape, heads, kv):
    b, q, n, d, w, layout, offset, kind, scale, dtype = shape
    if not (q == n and not offset and not kind and scale == d and dtype == "f32" and w > 0):
        raise ValueError("unsupported precision comparison")
    expected = list(reference(shape, heads, kv))
    result = dict(args=shape, heads=heads, key_heads=kv, elements=len(expected))
    for backend in ("mlx", "metal"):
        rows, wall, rss = invoke(exe, ["f32", b, n, d, w, layout, heads, kv, backend])
        if rows[0].decode() != backend or len(rows) != len(expected)+1:
            raise ValueError(("missing float32 tensor values", backend, shape))
        result[backend] = dict(process_ms=wall, peak_rss_bytes=rss,
                               **compare(rows[1:], expected, dtype))
    return result


def precise_cases():
    for shape in dict.fromkeys(cases()):
        _, q, n, depth, width, _, offset, kind, scale, dtype = shape
        if q == n and width > 0 and not offset and not kind and scale == depth and dtype == "f32":
            yield shape, 1, 1
    for heads, kv in ((4, 4), (4, 2), (4, 1)):
        for n, d, width, layout in ((7, 32, 5, 2), (33, 64, 34, 1), (67, 128, 16, 3),
                                    (129, 64, 63, 2), (17, 32, 1, 0), (9, 32, 6, 4)):
            yield (2, n, n, d, width, layout, 0, 0, d, "f32"), heads, kv


def shape_for(profile):
    b, q, n, d, w, layout, dtype = profile
    return b, q, n, d, w, layout, n-q, 0, d, dtype


def cases():
    for profile in PROFILE:
        yield shape_for(profile)
    for num, n in enumerate((1, 2, 7, 31, 32, 33, 127, 128, 129, 512)):
        for j, w in enumerate((1, 2, n, n+1)):
            for k, dtype in enumerate(("f32", "f16")):
                yield (1 if (j+k) % 2 else 4, n, n, 32, w, (num+j+k) % 3, 0, 0, 32, dtype)
    for q, n, w, offset, kind, scale in [
            (3, 3, 3, 0, 0, 32), (7, 7, 3, 2, 0, 32), (7, 7, 7, 0, 1, 32),
            (7, 7, 7, 0, 2, 32), (7, 7, 3, 0, 0, 64), (7, 31, 13, 24, 0, 32),
            (7, 3, 3, -4, 0, 32), (7, 7, 0, 0, 0, 32), (7, 7, 1 << 62, 0, 0, 32)]:
        yield 1, q, n, 32, w, 2, offset, kind, scale, "f32"


def measure(exe, profile, rounds, repetitions, verified):
    rows, elapsed, rss = invoke(exe, ["time", *profile, rounds, repetitions])
    b, q, n = profile[:3]
    names = MODES[:2] if q != n else MODES if profile[-1] == "f32" else MODES[:4]
    if len(rows) != len(names)*(rounds+1)*4:
        raise ValueError("wrong measurement count")
    first, raw, initial, peak = {}, {}, {}, {}
    order = [[] for _ in range(rounds+1)]
    for name in names:
        raw[name], initial[name], peak[name] = [], [], []
    for k in range(0, len(rows), 4):
        slot, dt, active, high = map(int, rows[k:k+4])
        name = names[slot]
        index = k//4//len(names)
        if dt <= 0 or name in order[index] or min(active, high) < 0:
            raise ValueError("timer floor or incomplete measurement")
        order[index].append(name)
        if index == 0:
            first[name] = dt
        else:
            raw[name].append(dt / repetitions)
        initial[name].append(active)
        peak[name].append(high)
    stats = {k: describe(v) for k, v in raw.items()}
    allowed = names[:2] if not verified["compiled_bit_mismatches"] else ["prepared"]
    best = min(allowed, key=lambda k: stats[k]["median"])
    result = dict(args=profile, kind="prefill" if q == n else "decode", process_ms=elapsed,
                  peak_rss_bytes=rss, first_us=first, raw_us=raw, order=order,
                  synced_us=stats, mlx_active_before_bytes=initial, mlx_reported_peak_bytes=peak,
                  best_existing=best, repetitions=repetitions, rounds=rounds)
    if q == n:
        result.update(vs_existing=paired(raw[best], raw["window"]),
                      vs_rebuild=paired(raw["dense"], raw["window"]))
    if "metal-f32" in raw:
        result.update(vs_f32=paired(raw["mlx-f32"], raw["metal-f32"]),
                      vs_stock=paired(raw[best], raw["metal-f32"]),
                      stock_within_tolerance=not verified["counts"]["violations"])
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("--timing", type=Path, help="time only the companion of this completed numeric audit")
    parser.add_argument("--precise", action="store_true", help="audit the explicit float32 implementations")
    parser.add_argument("--precise-audit", type=Path, help="completed precision audit for timing")
    parser.add_argument("--rounds", type=int, default=24)
    parser.add_argument("--repetitions", type=int, default=3)
    args = parser.parse_args()
    if args.rounds < 2 or args.rounds % 2 or args.repetitions < 1:
        parser.error("expected even rounds and positive repetitions")
    exe = args.executable.resolve(strict=True)
    root = Path(os.environ.get("LISPECT_MLX_DIR", "/opt/homebrew/opt/mlx"))
    lib = root/"lib/libmlx.dylib"
    linked = subprocess.check_output(["otool", "-L", exe], text=True)
    if str(lib) not in linked:
        raise ValueError("unexpected MLX library")
    report = dict(schema=1, version=platform.release(), binary=fingerprint(exe),
                  library=fingerprint(lib), header=fingerprint(root/"include/mlx/fast.h"),
                  source=fingerprint(ROOT/"tests/attention.lisp"), tolerance=LIMITS,
                  precision=getcontext().prec, backend="MLX Metal, explicit mask", default_enabled=False)
    if args.timing:
        if not args.precise_audit or args.precise:
            parser.error("timing requires both numerical audits")
        prior = json.loads(args.timing.read_bytes())
        accurate = json.loads(args.precise_audit.read_bytes())
        if any(old.get(k) != report[k] for k in ("source", "library", "header", "binary")
               for old in (prior, accurate)):
            raise ValueError("stale numeric audit")
        precise_ok = {tuple(r["args"]) for r in accurate["audit"] if r["heads"] == 1 and r["key_heads"] == 1
                      and all(r[name]["counts"]["violations"] == 0 for name in ("mlx", "metal"))}
        if any(shape_for(p) not in precise_ok for p in PROFILE if p[-1] == "f32" and p[1] == p[2]):
            raise ValueError("unchecked float32 timing")
        verified = {tuple(row["args"]): row for row in prior["audit"] if row["bit_mismatches"] == 0}
        report["timings"] = [measure(exe, p, args.rounds, args.repetitions, verified[shape_for(p)]) for p in PROFILE]
    elif args.precise:
        report.update(backend="explicit f32, MLX reductions vs Metal", audit=[], errors=[])
        for shape, heads, kv in precise_cases():
            try:
                report["audit"].append(precise(exe, shape, heads, kv))
            except ValueError as e:
                report["errors"].append(dict(args=shape, heads=heads, key_heads=kv, error=str(e)))
        for negative in [("0", "1", "1", "metal"), ("3", "3", "2", "metal"), ("3", "1", "1", "unknown")]:
            invoke(exe, ["f32", 1, 5, 32, negative[0], 0, *negative[1:]],
                   "invalid attention window" if negative[0] == "0" else
                   "incompatible self-attention" if negative[1] == "3" else "expected mlx or metal")
        report["rejections"] = 3
        failed = report["errors"] or any(r[name]["counts"]["violations"]
                                         for name in ("mlx", "metal") for r in report["audit"])
        report["numerical"] = "FAIL" if failed else "PASS"
    else:
        for args0 in [(1, 2, 0), (1, 2, -1), (0, 2, 1), (1, 0, 1), (1 << 62, 2, 2)]:
            invoke(exe, ["reject", *args0], "invalid attention window")
        invoke(exe, ["reject", 1, 3, 1], "wrong document ID count")
        report["rejections"] = 6
        report["audit"], report["errors"] = [], []
        for shape in dict.fromkeys(cases()):
            try:
                report["audit"].append(audit(exe, shape))
            except ValueError as e:
                report["errors"].append(dict(args=shape, error=str(e)))
        failed = report["errors"] or any(r["counts"]["violations"] for r in report["audit"])
        report["numerical"] = "FAIL" if failed else "PASS"
    print(json.dumps(report, indent=2, allow_nan=False))
    return int(report.get("numerical") == "FAIL")


if __name__ == "__main__":
    raise SystemExit(main())
