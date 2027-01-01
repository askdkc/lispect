"""Compare upstream simdjson, direct Lispect ARM64, and both with the same optional array port."""
import argparse
from contextlib import nullcontext
from hashlib import sha256
import json
from pathlib import Path
import platform
import runpy
import shlex
from statistics import median
import struct
import subprocess
import tarfile
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
PORT = ROOT / "ports/simdjson-3.13.0"
CLIENT = Path(__file__).with_name("simdjson-client.cpp").resolve()
CASES = ROOT / "tests/simdjson-cases.py"
STATS = runpy.run_path(str(Path(__file__).with_name("optimizer_stats.py")))
NATIVE = runpy.run_path(str(ROOT / "tools/native-unit.py"))
BIND = runpy.run_path(str(PORT / "bind.py"))["bind"]
ARCHIVE = "07a1bb3587aac18fd6a10a83fe4ab09f1100ab39f0cb73baea1317826b9f9e0d"
PINNED = {"simdjson.cpp": "88cd013aa9ee1373165da4df654c0fd4b5bee04ed9d71a19f9d3fc200e33033f",
          "simdjson.h": "1c79430102c3c50cd8f646f6f0fea0d8c2f445f847aade9f3dce5ee91c58fd30"}
COMMON = ["-std=c++17", "-O3", "-DNDEBUG", "-fno-exceptions", "-DSIMDJSON_EXCEPTIONS=0"]
FLAGS = COMMON + ["-DSIMDJSON_THREADS_ENABLED=0", "-DSIMDJSON_IMPLEMENTATION_FALLBACK=0",
                  "-fno-discard-value-names", "-g0"]
EMPTY = {"PATH": "/nonexistent"}


def digest(data):
    return sha256(data).hexdigest()


def sha(path):
    return digest(path.read_bytes())


def output(*args):
    return subprocess.check_output(args, text=True, timeout=60).strip()


def key(*inputs):
    return digest(json.dumps(inputs, sort_keys=True).encode())


def write(path, data, stage):
    if path.is_symlink():
        raise ValueError("unexpected link " + path.name)
    if not path.exists() or path.read_bytes() != data:
        tmp = stage / "next"
        tmp.write_bytes(data)
        tmp.replace(path)


def extract(source, directory, stage):
    if sha(source) != ARCHIVE:
        raise ValueError("expected simdjson-3.13.0.tar.gz from Groonga 16.1.8")
    with tarfile.open(source, "r:gz") as archive:
        for name, expected in PINNED.items():
            member = archive.getmember("simdjson-3.13.0/singleheader/" + name)
            if not member.isfile():
                raise ValueError("expected regular amalgamated source")
            contents = archive.extractfile(member).read()
            if digest(contents) != expected:
                raise ValueError("unexpected upstream " + name)
            write(directory / name, contents, stage)


class Build:
    """All generated files stay in a dedicated work directory. Reuse by content."""
    def __init__(self, work, unit, stage):
        self.work = work
        self.unit = unit
        self.stage = stage
        self.receipt = work / "simdjson-build.json"
        self.old = json.loads(self.receipt.read_text()) if self.receipt.is_file() else {}
        self.clang = output("clang++", "--version").splitlines()[0]
        self.sdk = output("xcrun", "--sdk", "macosx", "--show-sdk-version")
        self.compiler = sha(unit)
        self.files = {}

    def build(self, name, identity, command):
        dest = self.work / name
        old = self.old.get(name, {})
        if dest.is_symlink():
            raise ValueError("unexpected output link " + name)
        if not (dest.is_file() and old.get("key") == identity and sha(dest) == old.get("sha256")):
            tmp = self.stage / name
            command(tmp)
            tmp.replace(dest)
        self.files[name] = {"key": identity, "sha256": sha(dest)}
        return dest

    def apple(self, name, command, sources):
        identity = key(self.clang, self.sdk, list(map(str, command)), [sha(p) for p in sources])
        return self.build(name, identity, lambda path: subprocess.run(
            [*command, "-o", path], cwd=self.work, check=True, timeout=180))

    def direct(self, source, name, includes=()):
        args = ["--compile-c", self.stage, source, "--no-clang", "-c"]

        def compile_unit(obj):
            if source.suffix == ".c":
                subprocess.run([self.unit, *args], check=True, env=EMPTY)
                (self.stage / "program").replace(obj)
            else:
                subprocess.run([self.unit, "--asm", source, obj], check=True, env=EMPTY)

        return self.build(name, key(self.compiler, sha(source), *(sha(x) for x in includes)), compile_unit)

    def parser(self):
        src = [self.work / name for name in PINNED]
        frontend = self.apple("parser.ll", ["clang++", *FLAGS, "-S", "-emit-llvm", "simdjson.cpp"], src)
        clang = self.apple("parser-clang.o", ["clang++", *FLAGS, "-c", "simdjson.cpp"], src)
        original = frontend.read_bytes()
        packet = subprocess.check_output([self.unit, "--import-checked"], input=original, env=EMPTY)
        program, effects, _ = NATIVE["checked_module"](original.decode(), frontend, packet)
        functions = len(effects.splitlines())
        if functions < 1:
            raise ValueError("empty parser")
        lispect = self.build("parser-lispect.o", key(self.compiler, digest(program)), lambda path: subprocess.run(
            [self.unit, "--unit", "-", path], input=program, env=EMPTY, check=True))
        return clang, lispect, functions, digest(program)

    def programs(self, installed):
        clang, lispect, functions, program_hash = self.parser()
        common = self.apple("cli.o", ["clang++", *FLAGS, "-I.", "-c", CLIENT],
                            [self.work / "simdjson.h", CLIENT])
        # Use identical ARM64 glue and unescape code in both port variants.
        glue = [self.direct(PORT / name, name[:-2] + ".o")
                for name in ("dispatch.s", "unescape.s", "rows.s", "compact.s")]
        shards = PORT / "shards.c"
        headers = sorted(PORT.glob("*.h"))
        binaries = {}
        for compiler, parser in (("clang", clang), ("lispect", lispect)):
            binaries[compiler] = self.apple(compiler, ["clang++", parser, common], [parser, common])
            patched = BIND(parser.read_bytes())
            bound = self.build(f"vt-{compiler}.o", digest(patched), lambda out: out.write_bytes(patched))
            if compiler == "clang":
                obj = self.apple("shards-clang.o", ["clang", "-O3", "-DNDEBUG", "-Wall", "-Wextra",
                                                    "-Werror", "-c", shards], [shards, *headers])
            else:
                obj = self.direct(shards, "shards.o", headers)
            parts = [bound, obj, *glue, common]
            binaries[compiler + "_port"] = self.apple("control" if compiler == "clang" else "accelerated",
                                                     ["clang++", *parts], parts)
        system = None
        if installed:
            version = output("pkg-config", "--modversion", "simdjson")
            lib = Path(output("pkg-config", "--variable=libdir", "simdjson")) / "libsimdjson.dylib"
            header = Path(output("pkg-config", "--variable=includedir", "simdjson")) / "simdjson.h"
            flags = shlex.split(output("pkg-config", "--cflags", "simdjson"))
            libs = shlex.split(output("pkg-config", "--libs", "simdjson"))
            exe = self.apple("brew", ["clang++", *COMMON, *flags, CLIENT, *libs], [CLIENT, header, lib])
            binaries["installed"] = exe
            system = {"version": version, "library_sha256": sha(lib), "header_sha256": sha(header)}
        write(self.receipt, json.dumps(self.files, sort_keys=True, indent=2).encode(), self.stage)
        info = dict(compiler=self.clang, sdk=self.sdk, flags=FLAGS, archive_sha256=ARCHIVE, sources=PINNED,
                    functions=functions, lir_sha256=program_hash, unit_sha256=self.compiler, installed=system,
                    client_sha256=sha(CLIENT), client_object_sha256=sha(common),
                    objects={k: {"sha256": sha(self.work/k), "bytes": (self.work/k).stat().st_size}
                             for k in self.files if k.endswith(".o")},
                    executables={k: sha(p) for k, p in binaries.items()},
                    port={p.name: sha(p) for p in sorted(PORT.iterdir()) if p.suffix in (".s", ".c", ".h", ".py")})
        return binaries, info


def pack(data):
    return struct.pack("<I", len(data)) + data


def execute(binary, data, *args):
    return subprocess.check_output([binary, *args], input=data, timeout=120)


def differential(binaries, cases, args):
    n, total = 0, 0
    answer, inputs = sha256(), sha256()
    chunk = bytearray()
    count = 0

    def compare(batch, size):
        expected = execute(binaries["clang"], batch, *args)
        if len(expected.splitlines()) != size:
            raise ValueError("short reference response")
        for k, exe in binaries.items():
            if k in ("clang", "installed"):
                continue
            actual = execute(exe, batch, *args)
            if actual != expected:
                at = next((i for i, (a, b) in enumerate(zip(expected.splitlines(), actual.splitlines()))
                           if a != b), size)
                raise ValueError(f"{k}: case {n-size+at} differed")
        answer.update(expected)
        inputs.update(batch)

    for data in cases:
        chunk.extend(pack(data))
        n += 1
        total += len(data)
        count += 1
        if len(chunk) >= 5_000_000:
            compare(chunk, count)
            chunk.clear()
            count = 0
    if count:
        compare(chunk, count)
    return dict(cases=n, bytes=total, sha256=inputs.hexdigest(), answers_sha256=answer.hexdigest())


def check_compactor(work):
    test = CASES.with_name("simdjson-compact.c")
    obj = work / "compact.o"
    with TemporaryDirectory(dir=work) as tmp:
        exe = Path(tmp) / "compact"
        subprocess.run(["clang", "-std=gnu17", "-O2", "-Wall", "-Wextra", "-Werror",
                        test, obj, "-o", exe], check=True)
        total, fallback = map(int, execute(exe, b"").split())
    if not 0 < fallback < total:
        raise ValueError("incomplete guard-page comparison")
    return dict(cases=total, fallback=fallback, source_sha256=sha(test), object_sha256=sha(obj))


def emacs_input():
    return b'[' + b','.join(['{"name":"東京","qty":15}'.encode()] * 4000) + b']'


def workloads(dictionary):
    yield "emacs", emacs_input(), 4000, 84000, "objects"
    # Same shape and byte count, without the exact runs in the Emacs input.
    import random
    rng = random.Random(53)
    cities = ["東京", "横浜", "神戸", "京都", "大阪"]
    rows = [{"name": rng.choice(cities), "qty": rng.randrange(10, 100)} for _ in range(4000)]
    varied = json.dumps(rows, ensure_ascii=False, separators=(",", ":")).encode()
    yield "varied", varied, len(rows), sum(6 + r["qty"] for r in rows), "objects"
    for name, rows, indent in [
            ("escapes", [{"name": ("foo...🧪." if i % 5 == 0 else 'bar\\"\t') + str(i),
                          "qty": (i*198789001) % 100000000, "x": [i + 0.32, i % 2 == 0, None]}
                         for i in range(2000)], 1),
            ("ascii", [{"name": "cabbage_"*23, "qty": i*997} for i in range(1000)], None)]:
        data = json.dumps(rows, ensure_ascii=False, indent=indent).encode()
        expected = sum(len(row["name"].encode()) + row["qty"] for row in rows)
        yield name, data, len(rows), expected, "objects"
    if dictionary:
        # Exactly the byte sequence sent to the Groonga load command.
        _, rows, data = runpy.run_path(str(CLIENT.with_name("groonga-search.py")))["corpus"](dictionary)
        yield "groonga", data, len(rows), sum(len(s.encode()) for row in rows for s in row), "strings"


def measure(binaries, data, count, checksum, mode, rounds):
    frame = pack(data)
    oracle = execute(binaries["clang"], frame).split()
    if oracle[0] != b"1" or oracle[1] != b"0" or oracle[3] != b"0":
        raise ValueError("invalid input")
    for name, exe in binaries.items():
        test = execute(exe, frame).split()
        # Library versions can legitimately differ in internal layout.
        if (test[:5] != oracle[:5] or (name != "installed" and test != oracle)):
            raise ValueError(f"{name}: different parsed values")
    expected = dict(utf8=1, dom=count, dom_fields=checksum, ondemand_fields=checksum)
    tasks = ("utf8", "minify", "stage1", "dom", "dom_fields", "ondemand_fields")
    samples = {task: {name: [] for name in binaries} for task in tasks}
    repeat = max(2, min(80, 24_000_000 // len(data)))
    orders = STATS["schedule"](binaries, rounds)
    for i, order in enumerate(orders, -1):
        for name in order:
            raw = execute(binaries[name], frame, str(repeat), mode)
            if len(raw.splitlines()) != len(tasks):
                raise ValueError("incomplete timing")
            for task, row in zip(tasks, raw.splitlines()):
                label, value, ns = row.split()
                if (label.decode() != task or expected.setdefault(task, int(value)) != int(value)
                        or int(ns) < 1):
                    raise ValueError(f"{name} failed {task}")
                if i >= 0:
                    samples[task][name].append(int(ns) / repeat / 1e6)
    results = {}
    for task, times in samples.items():
        med = {name: median(v) for name, v in times.items()}
        comparisons = {k: STATS["paired"](times[k], times["lispect_port"])
                       for k in ("clang", "clang_port", "lispect", "installed") if k in times}
        results[task] = dict(median_ms=med, samples_ms=times, port_elapsed=comparisons,
                             direct_elapsed=STATS["paired"](times["clang"], times["lispect"]),
                             direct_vs_clang=med["clang"] / med["lispect"],
                             port_vs_clang=med["clang"] / med["lispect_port"],
                             port_vs_matched=med["clang_port"] / med["lispect_port"])
    return dict(bytes=len(data), sha256=digest(data), repeats=repeat, checks=expected,
                warmup_order=orders[0], orders=orders[1:],
                balanced_transitions=(rounds % (len(binaries) * (len(binaries)-1)) == 0),
                answers_sha256=digest(b" ".join(oracle)), results=results)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("archive", type=Path)
    ap.add_argument("--unit", type=Path, default=ROOT / "target/arm64/lispect-unit")
    ap.add_argument("--work", type=Path, help="dedicated directory for reusable objects")
    ap.add_argument("--data", type=Path, help="local directory with corpus.json")
    ap.add_argument("--rounds", type=int, help="use multiples of 12 (20 with --installed) for balanced neighbours")
    ap.add_argument("--installed", action="store_true", help="also time the pkg-config installation separately")
    ap.add_argument("--verify", action="store_true", help="run the additional differential corpus")
    args = ap.parse_args()
    size = 5 if args.installed else 4
    if args.rounds is None:
        args.rounds = 20 if args.installed else 24
    if args.rounds < size or args.rounds % size:
        ap.error(f"use a positive multiple of {size} rounds")
    unit = args.unit.resolve(strict=True)
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        ap.error("this benchmark targets Apple silicon")
    ctx = nullcontext(args.work) if args.work else TemporaryDirectory(prefix="lispect-simdjson-")
    with ctx as path:
        work = Path(path).resolve()
        work.mkdir(exist_ok=True, parents=True)
        if not (work / "simdjson-build.json").is_file() and any(work.iterdir()):
            raise ValueError("expected an empty or initialized simdjson work directory")
        with TemporaryDirectory(dir=work) as tmp:
            stage = Path(tmp)
            extract(args.archive, work, stage)
            binaries, build = Build(work, unit, stage).programs(args.installed)
        report = dict(build=build, rounds=args.rounds, host=platform.mac_ver()[0], arch=platform.machine(),
                      script_sha256=sha(Path(__file__)), case_generator_sha256=sha(CASES))
        if args.verify:
            cases = runpy.run_path(str(CASES))
            report["validation"] = {
                "documents": differential(binaries, cases["documents"](emacs_input()), []),
                "series": differential(binaries, cases["series"](), []),
                "columns": differential(binaries, cases["columns"](), []),
                "runs": differential(binaries, cases["runs"](), []),
                "strings": differential(binaries, cases["strings"](), ["check-string"]),
                "compact": check_compactor(work),
                "whitespace": differential(binaries, cases["whitespace"](), []),
                "overlap": differential(binaries, cases["whitespace"](), ["in-place"]),
                "shards": differential(binaries, cases["large"](), []),
                "in_place": differential(binaries, cases["large"](), ["in-place"]),
            }
        report["workloads"] = {name: measure(binaries, data, count, expected, mode, args.rounds)
                               for name, data, count, expected, mode in workloads(args.data)}
        if sha(unit) != build["unit_sha256"] or any(sha(p) != build["executables"][k] for k, p in binaries.items()):
            raise ValueError("compiler or executable changed during timing")
        print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
