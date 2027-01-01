"""Offline checks. No Groonga build or private dictionary is required."""
from collections import Counter
from copy import deepcopy
import json
from math import isclose
from pathlib import Path
import runpy
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
NATIVE = ROOT / "bench/native"
sys.path.insert(0, str(NATIVE))
from optimizer_stats import schedule
summary = runpy.run_path(str(NATIVE / "groonga-summary.py"))["summarize"]
runner = runpy.run_path(str(NATIVE / "groonga-search.py"))


def fixture():
    # An artificial 24-round trace. A spike rotates through the groups
    # so summing the group medians would give the wrong round totals.
    counts = dict(exact=12, prefix=12, fulltext=12, combined=6)
    data = dict(rounds=24, cache_limit=0, warmup_batches_per_case=1,
                builds=dict(clang="A", lispect="B"), load_and_flush_ms=dict(clang=8, lispect=9),
                checks={k: dict(queries=n, hits=[i+1 for i in range(n)]) for k, n in counts.items()})
    for key, scale in (("batch_ms", 1), ("server_batch_ms", 0.5)):
        data[key] = {}
        for name, base in (("clang", (1, 2, 3, 4)), ("lispect", (2, 2, 6, 8))):
            data[key][name] = {k: [scale*(base[j] + 2*(i % 4 == j)) for i in range(24)]
                               for j, k in enumerate(counts)}
    return data


def rejects(fn, *args):
    try:
        fn(*args)
    except (ValueError, FileExistsError, FileNotFoundError):
        return
    raise AssertionError(f"invalid input accepted by {fn.__name__}")


for n in range(3, 9):
    for cycles in (1, 2):
        rounds = cycles * n * (n-1)
        names = list(range(n))
        design = schedule(names, rounds)
        assert design == schedule(names, rounds)
        assert len(design) == rounds+1 and all(sorted(row) == names for row in design)
        rows = design[1:]
        positions = Counter((i, k) for row in rows for i, k in enumerate(row))
        within = Counter((a, b) for row in rows for a, b in zip(row, row[1:]))
        between = Counter((a[-1], b[0]) for a, b in zip(design, rows))
        for a in names:
            for b in names:
                assert positions[a, b] == cycles * (n-1)
                assert within[a, b] == (0 if a == b else cycles * (n-1))
                assert between[a, b] == (0 if a == b else cycles)
assert schedule("AB", 2) == [list("BA"), list("AB"), list("BA")]
rejects(schedule, "AA", 4)
rejects(schedule, "ABC", 4)
print("Balanced positions and all ordered neighbours, including round boundaries, passed")

baseline = fixture()
result = summary(baseline)
assert result["responses_per_build"] == 1008
for column, old, new in [("batch_ms", 12, 20), ("server_batch_ms", 6, 10)]:
    row = result[column]["lispect"]
    assert isclose(row["control"]["median"], old, abs_tol=1e-7)
    assert isclose(row["candidate"]["median"], new, abs_tol=1e-7)
    assert isclose(row["ratio"], new/old, abs_tol=1e-7)
wall = result["batch_ms"]["lispect"]
assert isclose(wall["geometric_mean"], 8**0.25, abs_tol=1e-7)
assert isclose(wall["fulltext_combined_fraction"], 7/8, abs_tol=1e-7)
assert wall["ci95"][0] <= wall["ratio"] <= wall["ci95"][1]
for size in (2, 3, 4, 6):
    orders = [runner["order_for"](range(size), i, True) for i in range(24)]
    for a in range(size):
        for b in range(size):
            assert sum(order[b] == a for order in orders) == 24//size
            if a != b:
                assert sum(order.index(a) < order.index(b) for order in orders) == 12
bad = [
    lambda d: d.pop("rounds"),
    lambda d: d.pop("checks"),
    lambda d: d["batch_ms"].pop("clang"),
    lambda d: d["server_batch_ms"]["lispect"].pop("prefix"),
    lambda d: d["checks"]["fulltext"].update(queries=11),
    lambda d: d["checks"]["prefix"]["hits"].pop(),
    lambda d: d["checks"]["prefix"]["hits"].__setitem__(0, -1),
    lambda d: d["batch_ms"]["clang"]["prefix"].pop(),
    lambda d: d["server_batch_ms"]["lispect"]["combined"].append(10),
    lambda d: d.update(rounds=0),
    lambda d: d.update(rounds=True),
    lambda d: d.update(cache_limit=1),
    lambda d: d["load_and_flush_ms"].update(clang=-1),
    lambda d: d["batch_ms"]["lispect"]["fulltext"].__setitem__(0, float("nan")),
    lambda d: d["server_batch_ms"]["clang"]["exact"].__setitem__(0, float("inf")),
    lambda d: d["server_batch_ms"]["clang"]["exact"].__setitem__(1, -0.1),
    lambda d: d["batch_ms"]["clang"]["exact"].__setitem__(0, True),
]
for mutate in bad:
    variant = deepcopy(baseline)
    mutate(variant)
    rejects(summary, variant)

with TemporaryDirectory() as tmp:
    folder = Path(tmp)
    private_name = "local-input.json"
    source = folder / private_name
    source.write_text(json.dumps([["id", "テスト", "てすと", "本文"]]))
    spec = dict(files=[private_name], fulltext=["語"]*12, combined=["文 OR 語"]*6)
    manifest = folder / "corpus.json"
    manifest.write_text(json.dumps(spec))
    info, rows, data = runner["corpus"](folder)
    assert private_name not in json.dumps(info) and json.loads(data) == rows
    queries = runner["queries"](rows, runner["search_terms"](folder))
    assert [len(v) for v in queries.values()] == [12, 12, 12, 6]
    spec["combined"][1] = "語\n別"
    manifest.write_text(json.dumps(spec))
    rejects(runner["search_terms"], folder)
    source.write_text(json.dumps(rows*2))
    rejects(runner["corpus"], folder)

with TemporaryDirectory() as tmp:
    dest = Path(tmp) / "measurement.json"
    publish = runner["publish"]
    rejects(publish, dest / "nested", baseline)
    rejects(publish, dest, {"bad": float("nan")})
    assert not list(Path(tmp).iterdir())
    publish(dest, baseline)
    rejects(publish, dest, result)
    assert json.loads(dest.read_text()) == baseline
    assert list(Path(tmp).iterdir()) == [dest]
print("Groonga synthetic 24 x 42, paired statistics,",
      len(bad), "invalid reports and atomic publication passed")
