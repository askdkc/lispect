"""Generate a common CL script and verify every sample before reporting."""
import argparse
from pathlib import Path
from statistics import median
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
CASES = [
    ("count", "branch-count", 65536),
    ("bins", "histogram", 65536),
    ("zero", "modular-product", 73728),
    ("nonzero", "modular-product", 65536),
    ("xor", "parity-fold", 65536),
    ("recurrence", "polynomial-step", 65536),
]


def reference(bounds):
    # One literal pass, without periodic shortcuts or machine integer limits.
    hits = bits = 0
    product = 1
    state = 7
    bins = [0] * 32
    results = {}
    for i in range(max(bounds) + 1):
        if i in bounds:
            results[i] = dict(zip(
                ("branch-count", "histogram", "modular-product",
                 "parity-fold", "polynomial-step"),
                (hits, max(bins), product, bits, state)))
        hits += i * 31 % 97 < 23
        bins[i * i % 32] += 1
        product = product * (i + 1) % 65537
        bits ^= i * 13 + (i >> 3)
        state = (state * state + i) % 100003
    return results


def generate(path, general, rounds, reps, shift):
    source = [general.read_text(), (HERE / "periodic.cl").read_text()]
    edges = {0, 1, 2, 3, 4, 5, 65535, 65536, 65537, 65538, 999937, 1000000}
    for d in (32, 97):
        edges.update(k * d + delta for k in (1, 2, 31) for delta in (-1, 0, 1))
    inputs = {}
    for key, _, base in CASES:
        n = base + shift if key == "zero" else base - shift
        inputs[key] = [n - ((j * 4051) & 8191) for j in range(reps)]
    ref = reference(edges.union(*inputs.values()))
    for fn in [*ref[0], "check-large", "check-wide", "check-batch", "measure-periodic"]:
        source.extend([f"(compile '{fn})", f"(assert (compiled-function-p #'{fn}))"])
    for n in sorted(edges):
        for fn, value in ref[n].items():
            source.append(f"(assert (= ({fn} {n}) {value}))")
    # Largest eligible mask and first ineligible modulus.
    for d, expr in [(128, "(logand i 127)"), (129, "(mod i 129)")]:
        source.append(f"""(defun probe-{d} (n)
  (let ((x 9)) (dotimes (i n x) (when (< {expr} 17) (incf x)))))
(compile 'probe-{d})""")
        for n in (0, d-1, d, d+1, 2*d-1, 2*d, 2*d+1):
            value = 9 + sum(i % d < 17 for i in range(n))
            source.append(f"(assert (= (probe-{d} {n}) {value}))")
    for count in (3, 4, 5, 15):
        total = sum(2**61 - 1 + n * (n - 1) // 2 for n in range(25, 25-count, -1))
        source.append(f"(assert (= (check-batch #'check-large 25 {count}) {total}))")
    source.extend(["(assert (= (check-wide 3) 9223372036854775809))",
                   "(assert (= (check-batch #'modular-product 2 5) 6))"])
    expected = {}
    for key, fn, _ in CASES:
        values = [ref[n][fn] for n in inputs[key]]
        if key in ("zero", "nonzero") and any((v == 0) != (key == "zero") for v in values):
            raise ValueError(key)
        expected[key] = sum(values)
    order = []
    for r in range(rounds):
        for j in range(len(CASES)):
            key, fn, _ = CASES[(j + r) % len(CASES)]
            order.append(key)
            source.append(f"(measure-periodic '{key} '{fn} {inputs[key][0]} {reps})")
    path.write_text("\n".join(source) + "\n")
    return order, expected


def run(command, log, order, expected, reps):
    with log.open("w") as out:
        subprocess.run(command, stdout=out, check=True)
    lines = log.read_text().lower().splitlines()
    if len(lines) != len(order):
        raise ValueError(f"unexpected sample count in {log}")
    samples = {key: [] for key in expected}
    for key, line in zip(order, lines):
        label, *fields = line.split()
        count, ticks, rate, checksum = map(int, fields)
        if (label, count, checksum) != (key, reps, expected[key]) or min(ticks, rate) <= 0:
            raise ValueError(f"{log}: expected {key} {reps} {expected[key]}, got {line}")
        samples[key].append(1e6 * ticks / rate / count)
    return {key: median(times) for key, times in samples.items()}


def typed_sbcl(path):
    # Give SBCL explicit ranges for the same six loops. Keep safety checks.
    lines = path.read_text().splitlines()
    for fn, var, hi in [
        ("branch-count", "hits", 1000000),
        ("modular-product", "p", 65536),
        ("parity-fold", "x", 2**24 - 1),
        ("polynomial-step", "x", 100002),
        ("histogram", None, None),
    ]:
        start = lines.index(f"(defun {fn} (n)")
        lines.insert(start + 1, "  (declare (type (integer -2 1000000) n) (optimize (speed 3)))")
        if var:
            lines.insert(start + 3, f"    (declare (type (integer 0 {hi}) {var}))")
        else:
            lines.insert(start + 3, "    (declare (type (simple-vector 32) bins))")
    typed = path.with_name("typed.cl")
    typed.write_text("\n".join(lines) + "\n")
    return typed


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("build", type=Path)
    parser.add_argument("--shift", type=int, default=0, choices=range(8192), metavar="0..8191")
    parser.add_argument("--rounds", type=int, default=9)
    parser.add_argument("--reps", type=int, default=256)
    args = parser.parse_args()
    if args.rounds < 1 or not 1 <= args.reps <= 8192:
        parser.error("need positive rounds and 1..8192 calls")
    general = args.build / "bench/sbcl/general.cl"
    if not general.is_file() or not (args.build / "full/first").is_file():
        parser.error("expected the directory printed by periodic-build.sh")
    output = Path(tempfile.mkdtemp(prefix="samples-", dir=args.build))
    print(f"Scripts and logs in {output}", flush=True)
    path = output / "periodic.cl"
    order, expected = generate(path, general, args.rounds, args.reps, args.shift)
    results = []
    for name, command in [
        ("short", [args.build / "target/arm64/lispect-cl", "--step-limit=1000000000"]),
        ("full", [args.build / "full/first", "--step-limit=1000000000"]),
        ("sbcl", ["sbcl", "--script"]),
    ]:
        results.append(run([*command, path], path.with_suffix("." + name),
                           order, expected, args.reps))
    typed = run(["sbcl", "--script", typed_sbcl(path)], path.with_suffix(".typed"),
                order, expected, args.reps)
    short, full, sbcl = results
    print("median us/call   short      full      SBCL     typed   full/short   SBCL/full  typed/full")
    for k in expected:
        print(f"{k:12} {short[k]:9.3f} {full[k]:9.3f} {sbcl[k]:9.3f}"
              f" {typed[k]:9.3f} {full[k]/short[k]:12.2f} {sbcl[k]/full[k]:11.2f}"
              f" {typed[k]/full[k]:11.2f}")


if __name__ == "__main__":
    main()
