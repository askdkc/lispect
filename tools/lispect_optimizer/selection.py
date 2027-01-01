"""Deterministic offline search. A cache entry can only order trials."""
from dataclasses import dataclass
from hashlib import sha256
import json
from math import floor, isfinite
import os
from pathlib import Path
import platform
import shutil
from statistics import median
import subprocess
import sys
import tempfile
from time import monotonic

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/"bench/native"))
from optimizer_stats import paired, samples


class Exhausted(Exception):
    """The caller must retain its default if a planned measurement is incomplete."""


class Budget:
    def __init__(self, *, candidates=64, measurements=8, nodes=4096, seconds=30,
                 iterations=4, clock=monotonic):
        for n, cap in ((candidates, 64), (measurements, 8), (nodes, 4096), (iterations, 4)):
            if type(n) is not int or not 0 <= n <= cap:
                raise ValueError("search limit outside supported range")
        if type(seconds) not in (int, float) or not isfinite(seconds) or not 0 <= seconds <= 30:
            raise ValueError("invalid time budget")
        self.candidates, self.measurements, self.nodes = candidates, measurements, nodes
        self.seconds, self.iterations = seconds, iterations
        self.clock, self.start = clock, clock()
        self.tried = self.timed = self.used = 0

    def zero(self):
        return min(self.candidates, self.measurements, self.nodes, self.seconds, self.iterations) == 0

    def remaining(self):
        left = self.seconds - (self.clock() - self.start)
        if left <= 0 or self.zero():
            raise Exhausted("time" if not self.zero() else "zero")
        return left

    def reserve(self, kind, cost=0):
        self.remaining()
        if kind in ("candidate", "proposal"):
            if type(cost) is not int or cost < 1:
                raise ValueError("expected positive expression size")
            if self.tried >= self.candidates or self.used+cost > self.nodes:
                raise Exhausted("candidate or node limit")
            self.tried += 1
            self.used += cost
        elif kind == "measurement":
            if self.timed >= self.measurements:
                raise Exhausted("measurement limit")
            self.timed += 1
        else:
            raise ValueError("unsupported search operation")


TWO = "interval.two-exclusions"
AXIS = "interval.axis-cache"
WINDOW = "window.residual"
SQUARES = "series.quadratic"
FLAGS = {
    "default": (),
    "original": ("--no-interval",),
    "pair": ("--opt-in", TWO),
    "axis": ("--opt-in", AXIS),
    "axis-pair": ("--opt-in", TWO, "--opt-in", AXIS),
    "window": ("--opt-in", WINDOW),
    "exact-factors": ("--opt-in", SQUARES),
    "loop": ("--disable-rule", SQUARES),
    "concat": ("--disable-rule", "bytes.table"),
}


def candidates(regions, backend):
    known = {r["rule"] for r in regions if r["matched"]}
    ordered = ["default"]
    if TWO in known:
        ordered.append("pair")
        if backend == "arm64":
            ordered.append("axis-pair")
    if "interval.projection" in known:
        ordered.append("original")
        if backend == "arm64":
            ordered.append("axis")
    if WINDOW in known:
        ordered.append("window")
    if backend == "arm64":
        if SQUARES in known:
            ordered.extend(["exact-factors", "loop"])
        if "bytes.table" in known:
            ordered.append("concat")
    return ordered


def amortize(old, new, dispatch, setup):
    """Smallest integer N satisfying the strict break-even inequality."""
    if any(not isfinite(x) or x < 0 for x in (old, new, dispatch, setup)):
        raise ValueError("invalid cost")
    saving = old - new - dispatch
    return floor(setup / saving)+1 if saving > 0 else None


@dataclass(frozen=True)
class Policy:
    first: str
    split: int = None
    second: str = None
    feature: int = 0

    def pick(self, row):
        return self.first if self.split is None or row[self.feature] <= self.split else self.second


def choose(data, policies):
    # A tie goes to the default, then a single build, then enumeration order.
    return min(policies, key=lambda p: (median(data.totals(p)), p != Policy("default"),
                                        p.split is not None))


class Statistics:
    """Each row has one aligned vector per build. Always sum before bootstrapping."""
    def __init__(self, rows, values):
        if not rows or "default" not in values or not values["default"]:
            raise ValueError("missing control samples")
        self.rows, self.values = rows, values
        self.rounds = len(values["default"][0])
        for tests in values.values():
            if len(tests) != len(rows):
                raise ValueError("missing measured inputs")
            for vector in tests:
                if min(samples(vector, self.rounds)) <= 0:
                    raise ValueError("timer resolution insufficient")

    def totals(self, policy, which=None):
        if which is None:
            which = range(len(self.rows))
        groups = [self.values[policy.pick(self.rows[j])][j] for j in which]
        return list(map(sum, zip(*groups)))

    def best_fixed(self, subset=None):
        return min(self.values, key=lambda name: (median(self.totals(Policy(name), subset)),
                                                  name != "default"))

    def train(self, feature, limit):
        # Evaluate at most four deterministic one-split policies in addition
        # to the individual measured implementations. No randomized search.
        choices = [Policy(key) for key in self.values]
        thresholds = sorted({row[feature] for row in self.rows})[:-1]
        if len(thresholds) > limit:
            # Bisect the largest remaining range, breaking ties to the left.
            bins = [(0, len(thresholds))]
            selected = []
            for _ in range(limit):
                lo, hi = max(bins, key=lambda p: (p[1]-p[0], -p[0]))
                bins.remove((lo, hi))
                mid = (lo+hi)//2
                selected.append(thresholds[mid])
                bins.extend([(lo, mid), (mid+1, hi)])
            thresholds = selected
        for threshold in thresholds:
            left = [i for i, row in enumerate(self.rows) if row[feature] <= threshold]
            right = [i for i, row in enumerate(self.rows) if row[feature] > threshold]
            a, b = self.best_fixed(left), self.best_fixed(right)
            if a != b:
                choices.append(Policy(a, threshold, b, feature))
        return choices

    def summary(self, proposed):
        fixed = self.best_fixed()
        chosen = self.totals(proposed)
        control = self.totals(Policy("default"))
        comparison = paired(self.totals(Policy(fixed)), chosen)
        individual = [median(self.values[proposed.pick(row)][j])/median(self.values["default"][j])
                      for j, row in enumerate(self.rows)]
        return dict(best_fixed=fixed, vs_default=paired(control, chosen), vs_fixed=comparison,
                    input_ratios=individual, choices=[proposed.pick(r) for r in self.rows],
                    beats_fixed=(len(self.rows) >= 3 and comparison["ratio"] <= .95
                                 and comparison["ci95"][1] < 1 and max(individual) <= 1.05))


def strict_json(data):
    def unique(pairs):
        out = {}
        for key, value in pairs:
            if key in out:
                raise ValueError("duplicate field")
            out[key] = value
        return out

    def invalid(_):
        raise ValueError("nonfinite JSON")

    def finite(literal):
        value = float(literal)
        return value if isfinite(value) else invalid(value)

    return json.loads(data, object_pairs_hook=unique, parse_constant=invalid, parse_float=finite)


def hashed(data):
    return sha256(data).hexdigest()


def encode(value):
    return json.dumps(value, sort_keys=True, allow_nan=False, separators=(",", ":")).encode()


def cache_key(compiler, source, backend, inputs, feature):
    def tool(name):
        path = shutil.which(name)
        return hashed(Path(path).read_bytes()) if path else "absent"

    cpu = platform.processor()
    if sys.platform == "darwin":
        try:
            cpu = subprocess.check_output(["/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string"],
                                          text=True, timeout=1, stderr=subprocess.DEVNULL).strip()
        except (OSError, subprocess.TimeoutExpired, subprocess.CalledProcessError):
            cpu = ""
    elif sys.platform.startswith("linux"):
        try:
            cpu = next(line.split(":", 1)[1].strip() for line in Path("/proc/cpuinfo").read_text().splitlines()
                       if line.startswith("model name"))
        except (OSError, StopIteration):
            cpu = ""
    runtime = Path(os.environ.get("LISPECT_RUNTIME_DIR", str(ROOT/"compiler")))
    header = runtime/"lispect.h"
    # This controller has CPU implementations only. A GPU identity cannot
    # alias these records, even on the same host and identical source.
    return dict(schema=1, source=hashed(source), domain=hashed(encode(inputs)), feature=feature,
                rules=hashed(encode(FLAGS)), checker=hashed(compiler.read_bytes()), generator=backend,
                cpu=cpu, architecture=platform.machine(), os=platform.system(), release=platform.release(),
                gpu="unused", driver=tool("clang") if backend == "c" else "direct",
                libraries=[tool("z3"), platform.libc_ver()[1],
                           hashed(header.read_bytes()) if header.is_file() else "absent"],
                selector=hashed(Path(__file__).read_bytes()), numerics="bitexact", arithmetic="i64-wrap",
                layout="scalar-cli", shape=hashed(encode([len(x) for x in inputs])),
                environment=[platform.python_version(), os.environ.get("LISPECT_GC_STRESS", "")])


def hint(directory, key, allowed):
    if directory is None or not key.get("cpu"):
        return None
    try:
        path = directory/(hashed(encode(key))+".json")
        if not path.is_file() or path.is_symlink() or path.stat().st_size > 16384:
            return None
        obj = strict_json(path.read_bytes())
        if (not isinstance(obj, dict) or set(obj) != {"key", "priority", "checksum"}
                or encode(obj["key"]) != encode(key) or obj["priority"] not in allowed
                or obj["checksum"] != hashed(encode([key, obj["priority"]]))):
            return None
        return obj["priority"]
    except (ValueError, OSError, RecursionError, TypeError):
        return None


def record_hint(directory, key, priority):
    if directory is None or not key.get("cpu") or priority not in FLAGS:
        return False
    directory.mkdir(exist_ok=True, parents=True)
    path = directory/(hashed(encode(key))+".json")
    temp = None
    try:
        with tempfile.NamedTemporaryFile(dir=directory, delete=False) as f:
            temp = Path(f.name)
            f.write(encode(dict(key=key, priority=priority, checksum=hashed(encode([key, priority])))))
            f.flush()
            os.fsync(f.fileno())
        temp.replace(path)
        return True
    finally:
        if temp is not None:
            temp.unlink(missing_ok=True)
