"""Compare Groonga builds on a caller-supplied local corpus."""
import argparse
from contextlib import ExitStack
import hashlib
import json
import os
from pathlib import Path
import platform
import runpy
from statistics import median, geometric_mean
import subprocess
import tempfile
import time

SCHEMA = (
    "table_create Entries TABLE_HASH_KEY ShortText",
    "column_create Entries headword COLUMN_SCALAR ShortText",
    "column_create Entries reading COLUMN_SCALAR ShortText",
    "column_create Entries body COLUMN_SCALAR Text",
    "table_create Words TABLE_PAT_KEY ShortText --default_tokenizer TokenBigram --normalizer NormalizerAuto",
    "column_create Words text_index COLUMN_INDEX|WITH_POSITION Entries body",
    "table_create Heads TABLE_PAT_KEY ShortText",
    "column_create Heads by_head COLUMN_INDEX Entries headword",
    "table_create Readings TABLE_PAT_KEY ShortText",
    "column_create Readings by_reading COLUMN_INDEX Entries reading",
)


def digest(b):
    return hashlib.sha256(b).hexdigest()


def destination(path):
    parent = path.parent.resolve(strict=True)
    if not parent.is_dir() or not path.name or path.exists() or path.is_symlink():
        raise ValueError("report needs a fresh filename in an existing directory")
    return parent / path.name


def publish(path, result):
    """Only a complete JSON document can appear at the destination."""
    path = destination(path)
    data = (json.dumps(result, indent=2, allow_nan=False) + "\n").encode()
    with tempfile.NamedTemporaryFile(dir=path.parent) as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
        os.link(f.name, path)


def manifest(builds, old_launcher):
    """Snapshot the files we can observe now, not inferred historical tool hashes."""
    root = Path(__file__).resolve().parents[2]
    smoke = runpy.run_path(str(root / "tests/groonga-smoke.py"))
    launcher = root / "tools/lispect-cc"
    modes = {"raw": "--raw", "llvm": "--llvm", "direct": "--optimized",
             "direct_pgo": "--direct-pgo"}
    if "clang_pgo" in builds:
        modes["lispect"] = "--profiled"
    if (builds["lispect"] / "build.json").is_file():
        modes["before"] = "--optimized"
    identities = {}
    for label, folder in builds.items():
        base = folder.resolve(strict=True)
        port = base / "build.json"
        info = identities[label] = {}
        if port.is_file():
            metadata = json.loads(port.read_text())
            if metadata.get("backend") != "Lispect ARM64" or metadata["version"] != "16.1.8":
                raise ValueError("unrecognized Groonga port receipt")
            info.update(receipt_sha256=digest(port.read_bytes()), units=metadata["units"],
                        compiler_sha256=metadata["compiler"], base=metadata["base"])
            continue
        for filename in ("compile_commands.json", "config.h", "CMakeCache.txt"):
            info[filename] = digest((base/filename).read_bytes())
        if label in ("clang", "clang_pgo"):
            continue
        selected = old_launcher if label == "before" and old_launcher else launcher
        unit = selected.parent.parent / "target/arm64/lispect-unit"
        info.update(objects=smoke["check_build"](base, modes.get(label, ""), selected),
                    launcher_at_measurement=digest(selected.read_bytes()),
                    unit_at_measurement=digest(unit.read_bytes()))
    return identities


def environment():
    root = Path(__file__).resolve().parents[2]

    def git(*args):
        p = subprocess.run(["git", "-C", root, *args], capture_output=True)
        return p.stdout if not p.returncode else b""

    head = git("rev-parse", "HEAD").decode().strip()
    cpu = platform.processor()
    if platform.system() == "Darwin":
        cpu = subprocess.check_output(["/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string"],
                                      text=True).strip()
    return dict(system=platform.system(), os=platform.release(), machine=platform.machine(),
                cpu=cpu, python=platform.python_version(), commit=head or None,
                tracked_diff_sha256=digest(git("diff", "--binary", "HEAD")) if head else None,
                runner_sha256=digest(Path(__file__).read_bytes()), schema_sha256=digest(
                    "\n".join(SCHEMA).encode()))


def order_for(builds, index, balanced):
    labels = list(builds)
    offset = index % len(labels)
    rotated = labels[offset:] + labels[:offset]
    # All cyclic orders followed by their mirrors, so A precedes B as often
    # as B precedes A even when a third build participates.
    if balanced and len(labels) > 2 and (index // len(labels)) % 2:
        rotated.reverse()
    return rotated


def round_times(samples):
    # Sum groups from the same round before taking the median.
    return {name: median(sum(batch) for batch in zip(*groups.values()))
            for name, groups in samples.items()}


def specification(data):
    spec = json.loads((data / "corpus.json").read_bytes())
    if not isinstance(spec, dict):
        raise ValueError("expected a local corpus description")
    return spec


def corpus(data):
    spec = specification(data)
    paths, fields = spec.get("files"), spec.get("columns")
    if not isinstance(paths, list) or not paths or not all(isinstance(p, str) and p for p in paths):
        raise ValueError("expected a nonempty file list")
    if fields is not None and (not isinstance(fields, list) or len(fields) != 4 or
                               not all(isinstance(k, str) and k for k in fields)):
        raise ValueError("expected four column names")
    sources, rows = {}, []
    for number, name in enumerate(paths):
        raw = (data / name).read_bytes()
        records = json.loads(raw)
        if not isinstance(records, list):
            raise ValueError("expected an array of records")
        sources[f"input-{number}"] = dict(count=len(records), sha256=digest(raw))
        for r in records:
            row = [r.get(k) for k in fields] if fields and isinstance(r, dict) else r
            if not isinstance(row, list) or len(row) != 4 or not all(isinstance(x, str) for x in row):
                raise ValueError("expected key, headword, reading and body strings")
            rows.append(row)
    if len(rows) != len({r[0] for r in rows}) or not rows:
        raise ValueError("expected unique, nonempty records")
    encoded = json.dumps(rows, ensure_ascii=False, separators=(",", ":")).encode()
    return sources, rows, encoded


def search_terms(data):
    spec = specification(data)
    singles, pairs = spec.get("fulltext"), spec.get("combined")
    if not isinstance(singles, list) or len(singles) != 12 or not isinstance(pairs, list) or len(pairs) != 6:
        raise ValueError("expected 12 terms and six combinations")
    if any(not isinstance(w, str) or not w.isalpha() for w in singles):
        raise ValueError("invalid search term")
    for expr in pairs:
        words = expr.split(" ") if isinstance(expr, str) else []
        if (len(words) not in (2, 3) or (len(words) == 3 and words[1] != "OR")
                or not all(w.isalpha() for w in words)):
            raise ValueError("expected two terms separated by a space or OR")
    return singles, pairs


def queries(rows, terms=((), ())):
    # Query text and returned keys remain in memory during comparison.
    def examples(index, length=None):
        words = sorted({r[index][:length] for r in rows if r[index].isalpha() and len(r[index]) >= 2})
        if not words:
            raise ValueError("expected alphabetic lookup keys")
        return [words[i * len(words) // 12] for i in range(12)]

    base = "select Entries --cache no --output_columns _key --limit 20 --sort_keys "
    return {
        "exact": [base + f"""_key --filter 'headword == "{s}"'""" for s in examples(1)],
        "prefix": [base + f"""_key --filter 'reading @^ "{s}"'""" for s in examples(2, 1)],
        "fulltext": [base + "-_score,_key --match_columns body --query " + s
                     for s in terms[0]],
        "combined": [base + "-_score,_key --match_columns body --query '" + s + "'" for s in terms[1]],
    }


class Client:
    def __init__(self, build, home, *, existing=False):
        self.build = build.resolve(strict=True)
        self.home = home
        home.mkdir(exist_ok=existing)
        self.proc = None
        self.exe = self.build / "src/groonga"
        library = (self.build / "lib/libgroonga.dylib").resolve(strict=True)
        self.env = dict(os.environ, HOME=str(home), GRN_PLUGINS_DIR=str(self.build / "plugins"),
                        GRN_LOG_PATH=str(home / "log"), GRN_QUERY_LOG_PATH=str(home / "query"),
                        LC_ALL="en_US.UTF-8")
        info = subprocess.run([self.exe, "--version"], cwd=home, capture_output=True, text=True,
                              env=dict(self.env, DYLD_PRINT_LIBRARIES="1"), check=True)
        if str(library) not in info.stderr:
            raise RuntimeError("wrong libgroonga")
        self.version = info.stdout.splitlines()[0]
        self.binary = digest(library.read_bytes())
        self.executable = digest(self.exe.read_bytes())

    def check_inputs(self):
        library = self.build / "lib/libgroonga.dylib"
        if digest(library.read_bytes()) != self.binary or digest(self.exe.read_bytes()) != self.executable:
            raise ValueError("Groonga changed during timing")

    def open(self, new):
        self.server_ms = 0.0
        self.proc = subprocess.Popen([self.exe, *(["-n"] if new else []), "test"], cwd=self.home,
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=self.env)

    def command(self, cmd, payload=None):
        self.proc.stdin.write(cmd.encode() + b"\n")
        if payload is not None:
            self.proc.stdin.write(payload)
            self.proc.stdin.write(b"\n")
        self.proc.stdin.flush()
        raw = self.proc.stdout.readline()
        if not raw:
            raise RuntimeError(f"Groonga stopped at {cmd.split()[0]}, exit {self.proc.wait()}")
        reply = json.loads(raw)
        if reply[0][0]:
            raise RuntimeError(f"Groonga error {reply[0][0]} on {cmd.split()[0]}")
        self.server_ms += reply[0][2] * 1000
        return reply[1]

    def close(self):
        if self.proc is None:
            return
        self.proc.stdin.close()
        self.proc.stdout.close()
        if self.proc.wait(timeout=60):
            raise RuntimeError("Groonga failed to close")
        self.proc = None

    def create(self, encoded, count):
        self.open(True)
        try:
            for line in SCHEMA:
                self.command(line)
            start = time.perf_counter()
            n = self.command("load --table Entries --columns _key,headword,reading,body", encoded)
            self.command("io_flush")
            elapsed = (time.perf_counter() - start) * 1000
            if n != count:
                raise ValueError(f"loaded {n}, expected {count}")
            return elapsed
        finally:
            self.close()

    def prepare(self):
        self.open(False)
        self.command("cache_limit 0")
        if self.command("cache_limit") != 0:
            raise RuntimeError("query cache enabled")


def inspect_index(control, home, cases, expected):
    """Read the port's final database in the stock C++ implementation."""
    client = Client(control, home, existing=True)
    differences = {}
    try:
        client.prepare()
        for table, index in (("Heads", "by_head"), ("Readings", "by_reading"), ("Words", "text_index")):
            name = f"{table}.{index}"
            diff = client.command(f"index_column_diff {table} {index} --progress_log_level error")
            if diff != []:
                raise ValueError(f"posting mismatch in {name}")
            differences[name] = len(diff)
        for name, commands in cases.items():
            if [client.command(q) for q in commands] != expected[name]:
                raise ValueError(f"stock reader returned different {name} results")
        client.check_inputs()
        return dict(reader_sha256=client.binary, differences=differences,
                    queries=sum(map(len, cases.values())))
    finally:
        client.close()


def run(data, builds, rounds, load_rounds=1, verify_index=False, *, balanced=False):
    sources, rows, payload = corpus(data)
    cases = queries(rows, search_terms(data))
    with tempfile.TemporaryDirectory() as directory, ExitStack() as stack:
        clients = {name: Client(build, Path(directory) / name) for name, build in builds.items()}
        if len({c.version for c in clients.values()}) != 1:
            raise ValueError("build features differ")
        # Rotate fresh databases as well as queries. Keep only the last
        # database per build for the persistent search sessions.
        load_samples = {name: [] for name in clients}
        for i in range(load_rounds):
            for name in order_for(clients, i, balanced):
                if i == load_rounds - 1:
                    elapsed = clients[name].create(payload, len(rows))
                else:
                    with tempfile.TemporaryDirectory(dir=directory) as tmp:
                        elapsed = Client(builds[name], Path(tmp) / name).create(payload, len(rows))
                load_samples[name].append(elapsed)
        loads = {name: median(values) for name, values in load_samples.items()}
        samples = {name: {key: [] for key in cases} for name in builds}
        server = {name: {key: [] for key in cases} for name in builds}
        expected = {}
        for client in clients.values():
            stack.callback(client.close)
            client.prepare()
        for i in range(-1, rounds):
            for name in order_for(clients, max(i, 0), balanced):
                for case, commands in cases.items():
                    clients[name].server_ms = 0.0
                    start = time.perf_counter_ns()
                    replies = [clients[name].command(cmd) for cmd in commands]
                    elapsed = (time.perf_counter_ns() - start) / 1e6
                    if expected.setdefault(case, replies) != replies:
                        raise ValueError(f"mismatch at {case} in {name}, round {i}")
                    if i >= 0:
                        samples[name][case].append(elapsed)
                        server[name][case].append(clients[name].server_ms)
        for client in clients.values():
            client.close()
            client.check_inputs()
        inspection = inspect_index(builds["clang"], clients["lispect"].home, cases, expected) if verify_index else None
        medians = {name: {k: median(v) for k, v in groups.items()} for name, groups in samples.items()}
        internal = {name: {k: median(v) for k, v in groups.items()} for name, groups in server.items()}
        ratios = {name: {k: vals[k] / medians["clang"][k] for k in cases}
                  for name, vals in medians.items() if name != "clang"}
        builds_info = dict(clang="Release -O3", lispect="-O1, db_wal_recover.cpp -O0")
        if "before" in builds:
            builds_info["before"] = builds_info["lispect"]
        port = builds["lispect"] / "build.json"
        if port.is_file():
            metadata = json.loads(port.read_text())
            if metadata.get("backend") == "Lispect ARM64":
                if (metadata["library"]["output"] != clients["lispect"].binary or
                        metadata["cli"]["output"] != digest(clients["lispect"].exe.read_bytes())):
                    raise ValueError("stale Groonga build metadata")
                builds_info["lispect"] = "Lispect ARM64 base with direct --no-clang port units"
                if "before" in builds:
                    builds_info["before"] = "Lispect ARM64 base, -O3 except db_wal_recover.cpp -O0"
        if "raw" in builds:
            builds_info["raw"] = "-O0 -Xclang -disable-O0-optnone -Xclang -disable-llvm-passes"
        if "llvm" in builds:
            builds_info["llvm"] = "Lispect checked LLVM -O3, db_wal_recover.cpp -O0"
        if "clang_pgo" in builds:
            builds_info.update(lispect="Lispect checked LLVM -O3, db_wal_recover.cpp -O0, ThinLTO and PGO",
                               direct="Lispect direct ARM64 -O3, db_wal_recover.cpp -O0",
                               direct_pgo="Lispect direct ARM64 -O3 with Clang frontend PGO, db_wal_recover.cpp -O0",
                               clang_pgo="Clang -O3, ThinLTO and PGO")
        if "repeat" in builds:
            if (clients["repeat"].binary, clients["repeat"].executable) != (
                    clients["lispect"].binary, clients["lispect"].executable):
                raise ValueError("nonidentical A/A builds")
            builds_info["repeat"] = builds_info["lispect"]
        checks = {k: dict(queries=len(v), hits=[r[0][0][0] for r in v],
                          sha256=digest(json.dumps(v, sort_keys=True).encode())) for k, v in expected.items()}
        if any(not sum(info["hits"]) for info in checks.values()):
            raise ValueError("empty workload")
        return dict(version=clients["clang"].version, library_sha256={k: c.binary for k, c in clients.items()},
                    executable_sha256={k: c.executable for k, c in clients.items()},
                    verified_index=inspection,
                    input_files=sources, entries=len(rows), input_bytes=len(payload),
                    text_characters=sum(len(row[3]) for row in rows),
                    queries_sha256=digest(json.dumps(cases).encode()), checks=checks, rounds=rounds,
                    load_rounds=load_rounds,
                    builds=builds_info, median_round_ms=round_times(samples),
                    median_server_round_ms=round_times(server),
                    cache_limit=0, warmup_batches_per_case=1, median_server_batch_ms=internal,
                    load_and_flush_ms=loads, load_samples_ms=load_samples,
                    median_batch_ms=medians, elapsed_over_clang=ratios,
                    geometric_mean_ratio={k: geometric_mean(v.values()) for k, v in ratios.items()},
                    batch_ms=samples, server_batch_ms=server)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    parser.add_argument("clang", type=Path)
    parser.add_argument("lispect", type=Path)
    parser.add_argument("--before", type=Path, help="previous Lispect build with the same frontend flags")
    parser.add_argument("--repeat-lispect", action="store_true",
                        help="also measure the identical binary in an independent DB and process")
    parser.add_argument("--raw", type=Path, help="Lispect build without Clang optimization passes")
    parser.add_argument("--llvm", type=Path, help="Lispect checked LLVM build without LTO or PGO")
    parser.add_argument("--profiled", nargs=3, type=Path, metavar=("DIRECT", "DIRECT_PGO", "CLANG_PGO"),
                        help="compare profiled Lispect LLVM with both direct builds and profiled Clang")
    parser.add_argument("--rounds", type=int, default=24)
    parser.add_argument("--verify-index", action="store_true",
                        help="check the final Lispect DB and repeat the queries in stock Groonga after timing")
    parser.add_argument("--load-rounds", type=int, default=1, help="fresh loads per build, including flush")
    parser.add_argument("--report", type=Path, help="atomically publish JSON and run metadata to a new file")
    parser.add_argument("--before-launcher", type=Path, help="absolute launcher of the separate --before tree")
    args = parser.parse_args()
    builds = {"clang": args.clang, "lispect": args.lispect}
    if args.before:
        builds["before"] = args.before
    if args.repeat_lispect:
        if args.profiled or args.before:
            parser.error("run A/A separately from A/B and PGO")
        builds["repeat"] = args.lispect
    if args.raw:
        builds["raw"] = args.raw
    if args.llvm:
        builds["llvm"] = args.llvm
    if args.profiled:
        builds["direct"], builds["direct_pgo"], builds["clang_pgo"] = args.profiled
    if args.rounds < 1 or args.rounds % len(builds):
        parser.error("rounds must be a positive multiple of the number of builds")
    if args.load_rounds != 1 and (args.load_rounds < 1 or args.load_rounds % len(builds)):
        parser.error("load rounds must be one or a positive multiple of the number of builds")
    if args.before_launcher and (not args.before or not args.report):
        parser.error("--before-launcher requires --before and --report")
    if args.report:
        path = destination(args.report)
        if len(builds) > 2 and args.rounds % (2 * len(builds)):
            parser.error("report needs full forward and reverse rotations")
        identities = manifest(builds, args.before_launcher)
        meta = environment()
    result = run(args.data, builds, args.rounds, args.load_rounds, args.verify_index,
                 balanced=bool(args.report))
    if args.report:
        if manifest(builds, args.before_launcher) != identities:
            raise ValueError("Groonga build inputs changed during measurement")
        result["measurement"] = dict(environment=meta, artifacts=identities,
                                     response_count=args.rounds*sum(v["queries"] for v in result["checks"].values()),
                                     order=[order_for(builds, i, True) for i in range(args.rounds)],
                                     load_order=[order_for(builds, i, True) for i in range(args.load_rounds)])
        publish(path, result)
    print(json.dumps(result, indent=2, allow_nan=False))
