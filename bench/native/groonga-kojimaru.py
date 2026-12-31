"""Compare local Groonga builds on Kojimaru dictionary candidates, without exporting any text."""
import argparse
from contextlib import ExitStack
import hashlib
import json
import os
from pathlib import Path
from statistics import median, geometric_mean
import subprocess
import tempfile
import time

FILES = ("genkai-geometry-candidates.json", "jirin-geometry-candidates.json")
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


def corpus(data):
    sources = {}
    rows = []
    for name in FILES:
        raw = (data / name).read_bytes()
        records = json.loads(raw)
        sources[name] = dict(count=len(records), sha256=digest(raw))
        rows.extend([r["id"], r["headword"], r["reading"], r["original_text"]] for r in records)
    if len(rows) != len({r[0] for r in rows}) or not rows:
        raise ValueError("expected unique dictionary entry IDs")
    encoded = json.dumps(rows, ensure_ascii=False, separators=(",", ":")).encode()
    return sources, rows, encoded


def queries(rows):
    # Select evenly spaced examples present in this snapshot. Keep the
    # query strings and the returned keys out of the published report.
    def examples(index, length=None):
        words = sorted({r[index][:length] for r in rows if r[index].isalpha() and len(r[index]) >= 2})
        return [words[i * len(words) // 12] for i in range(12)]

    base = "select Entries --cache no --output_columns _key --limit 20 --sort_keys "
    return {
        "exact": [base + f"""_key --filter 'headword == "{s}"'""" for s in examples(1)],
        "prefix": [base + f"""_key --filter 'reading @^ "{s}"'""" for s in examples(2, 1)],
        "fulltext": [base + "-_score,_key --match_columns body --query " + s
                     for s in "日本 東京 京都 古語 春 夏 山 一 人 植物 動物 こと".split()],
        "combined": [base + "-_score,_key --match_columns body --query '" + s + "'"
                     for s in ("春 山", "日本 OR 東京", "人 一", "春 OR 夏", "山 OR 京都", "動物 OR 植物")],
    }


class Client:
    def __init__(self, build, home):
        self.build = build.resolve(strict=True)
        self.home = home
        home.mkdir()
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
        self.proc.stdin.close()
        self.proc.stdout.close()
        if self.proc.wait(timeout=60):
            raise RuntimeError("Groonga failed to close")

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


def run(data, builds, rounds):
    sources, rows, payload = corpus(data)
    cases = queries(rows)
    with tempfile.TemporaryDirectory() as directory, ExitStack() as stack:
        clients = {name: Client(build, Path(directory) / name) for name, build in builds.items()}
        if len({c.version for c in clients.values()}) != 1:
            raise ValueError("build features differ")
        loads = {name: c.create(payload, len(rows)) for name, c in clients.items()}
        samples = {name: {key: [] for key in cases} for name in builds}
        server = {name: {key: [] for key in cases} for name in builds}
        expected = {}
        order = list(clients)
        for client in clients.values():
            client.prepare()
            stack.callback(client.close)
        for i in range(-1, rounds):
            for name in order:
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
            if i >= 0:
                order = order[1:] + order[:1]
        medians = {name: {k: median(v) for k, v in groups.items()} for name, groups in samples.items()}
        internal = {name: {k: median(v) for k, v in groups.items()} for name, groups in server.items()}
        ratios = {name: {k: vals[k] / medians["clang"][k] for k in cases}
                  for name, vals in medians.items() if name != "clang"}
        builds_info = dict(clang="Release -O3", lispect="-O1, db_wal_recover.cpp -O0")
        if "raw" in builds:
            builds_info["raw"] = "-O0 -Xclang -disable-O0-optnone -Xclang -disable-llvm-passes"
        checks = {k: dict(queries=len(v), hits=[r[0][0][0] for r in v],
                          sha256=digest(json.dumps(v, sort_keys=True).encode())) for k, v in expected.items()}
        if any(not sum(info["hits"]) for info in checks.values()):
            raise ValueError("empty workload")
        return dict(version=clients["clang"].version, library_sha256={k: c.binary for k, c in clients.items()},
                    input_files=sources, entries=len(rows), input_bytes=len(payload),
                    queries_sha256=digest(json.dumps(cases).encode()), checks=checks, rounds=rounds,
                    builds=builds_info,
                    cache_limit=0, warmup_batches_per_case=1, median_server_batch_ms=internal,
                    load_and_flush_ms=loads, median_batch_ms=medians, elapsed_over_clang=ratios,
                    geometric_mean_ratio={k: geometric_mean(v.values()) for k, v in ratios.items()},
                    batch_ms=samples, server_batch_ms=server)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("data", type=Path)
    parser.add_argument("clang", type=Path)
    parser.add_argument("lispect", type=Path)
    parser.add_argument("--raw", type=Path, help="Lispect build without Clang optimization passes")
    parser.add_argument("--rounds", type=int, default=24)
    args = parser.parse_args()
    builds = {"clang": args.clang, "lispect": args.lispect}
    if args.raw:
        builds["raw"] = args.raw
    if args.rounds < 1 or args.rounds % len(builds):
        parser.error("rounds must be a positive multiple of the number of builds")
    print(json.dumps(run(args.data, builds, args.rounds), indent=2))
