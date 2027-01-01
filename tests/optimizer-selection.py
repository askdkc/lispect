"""Deterministic offline selection, provenance and budget failure tests."""
from copy import deepcopy
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT/"tools"))
from lispect_optimizer.selection import (Budget, Exhausted, Policy, Statistics, amortize,
    cache_key, candidates, choose, hint, record_hint, strict_json)
from lispect_optimizer.runner import approved


def fixed(values):
    return [[value]*24 for value in values]


def check():
    app = dict(scope="application", method="structural", status="pass")
    machine = dict(scope="machine_code", method="tested", status="not_run", reason="compile_only")
    loop = dict(rule="series.quadratic", rule_version=1, path="lispect/arm64", region="function-0/fold-0",
                reason="disabled", decision="fallback", selected="original", matched=True,
                agreement=True, degree=2, arithmetic="i64-wrap", emitted=False, authorized=False,
                domain="signed-half-open", order="ascending", step=1, effects="pure-total",
                executed="unknown", numerics="bitexact", checks=[app, machine])
    baseline = dict(loop, reason="structural", decision="accepted", selected="series",
                    authorized=True, emitted=True)
    wrong = dict(loop, rule="bytes.table")
    assert approved("loop", [loop], [baseline])
    assert not approved("loop", [wrong]) and not approved("concat", [loop]) and not approved("original", [loop])
    for change in (dict(matched=False), dict(authorized=True), dict(emitted=True), dict(step=2, degree=3),
                   dict(region="function-1/fold-0"), dict(path="lispect/c"), dict(reason="unsupported"),
                   dict(rule_version=True), dict(decision="accepted")):
        assert not approved("loop", [dict(loop, **change)], [baseline])
    other = dict(wrong, region="function-1/fold-0", matched=False, inputs_checked=0,
                 arithmetic="unsigned-byte", checks=[])
    assert approved("loop", [loop, other], [baseline, other])
    assert not approved("loop", [baseline, other], [baseline, other])
    exact = dict(baseline, selected="bounded-series", reason="proved", guard={"width": [1, 2147483647]},
                 fallback="series", obligations={"expected": 12, "passed": 12},
                 checks=[app, dict(scope="rule", method="smt", status="pass"), machine])
    assert approved("exact-factors", [exact], [baseline])
    for degree in (0, 1, 3, True, None, 2., "2"):
        assert not approved("exact-factors", [dict(exact, degree=degree)], [baseline])
        assert not approved("exact-factors", [exact], [dict(baseline, degree=degree)])
    for change in ({"agreement": False}, {"step": True}, {"region": "function-1/fold-0"},
                   {"guard": {"width": [True, 2147483647]}}, {"fallback": "original"},
                   {"obligations": {"expected": 11, "passed": 11}}, {"checks": []}):
        assert not approved("exact-factors", [dict(exact, **change)], [baseline])
    second = dict(baseline, region="function-1/fold-0")
    paired = [baseline, second]
    second_exact = dict(exact, region=second["region"])
    assert approved("exact-factors", [exact, second_exact], paired)
    assert not approved("default", [dict(baseline, rule="unknown")])
    assert not approved("default", [dict(baseline, checks=[])])
    assert not approved("default", [baseline], backend="c")
    assert not approved("default", [exact])
    for changes in (dict(checks=[]), dict(rule="future"), dict(degree=True),
                    dict(checks=[app, app, machine]), dict(reason="solver_unknown"),
                    dict(obligations={"expected": 12, "passed": 12.0})):
        assert not approved("exact-factors", [exact, dict(second_exact, **changes)], paired)
        assert not approved("exact-factors", [dict(second_exact, **changes), exact], paired[::-1])
    assert amortize(12, 2, 2, 80) == 11
    assert amortize(12, 10, 2, 1) is None and amortize(2, 3, 0, 0) is None
    rows = [(i,) for i in [10, 20, 30, 40, 50, 60]]
    times = Statistics(rows, {"default": fixed([10]*6), "alternative": fixed([12, 12, 12, 4, 4, 4])})
    policies = times.train(0, 4)
    assert policies == times.train(0, 4)
    proposed = choose(times, policies)
    assert proposed == Policy("default", 30, "alternative", 0), proposed
    equal = Statistics(rows, {"default": fixed([5]*6), "alternative": fixed([5]*6)})
    assert choose(equal, policies) == Policy("default")
    unseen = Statistics([(12,), (27,), (48,)], {"default": fixed([10]*3),
                                                 "alternative": fixed([12, 12, 4])})
    assert unseen.summary(proposed)["beats_fixed"]
    assert not equal.summary(proposed)["beats_fixed"]
    for bad in [[], [[0]], [[float("inf")]], [[-1]], [["10"]], [[True]], [[1], [1, 2]]]:
        try:
            Statistics([(0,)]*max(1, len(bad)), {"default": bad})
        except ValueError:
            continue
        raise AssertionError(bad)
    for bad in [b'{"x":0,"x":1}', b'{"value":NaN}', b'{"n":Infinity}']:
        try:
            strict_json(bad)
        except ValueError:
            continue
        raise AssertionError(bad)
    items = [{"matched": True, "rule": "interval.two-exclusions"}]
    plans = candidates(items, "arm64")
    assert plans[0] == "default" and len(set(plans)) == len(plans)
    assert plans == candidates(items*3, "arm64") and "axis-pair" not in candidates(items, "c")
    now = [0.]
    for kind in ("candidates", "measurements", "nodes", "seconds", "iterations"):
        budget = Budget(**{kind: 0}, clock=lambda: now[0])
        assert budget.zero()
        try:
            budget.reserve("candidate", 1)
        except Exhausted:
            pass
        else:
            raise AssertionError(kind)
    limit = Budget(candidates=2, measurements=1, nodes=12, seconds=1, clock=lambda: now[0])
    limit.reserve("candidate", 7)
    limit.reserve("measurement")
    for attempt in (("candidate", 6), ("measurement", 0)):
        try:
            limit.reserve(*attempt)
        except Exhausted:
            continue
        raise AssertionError(attempt)
    assert (limit.tried, limit.timed, limit.used) == (1, 1, 7)
    now[0] += 1
    try:
        limit.remaining()
    except Exhausted:
        pass
    else:
        raise AssertionError("expired selection")
    with TemporaryDirectory() as tmp:
        directory = Path(tmp)
        key = cache_key(Path(sys.executable), b"(print 42)", "arm64", [[1], [2], [3]], 0)
        if not key["cpu"]:
            assert not record_hint(directory, key, plans[-1])
            key["cpu"] = "fixed-test-machine"
        assert hint(directory, key, plans) is None
        record_hint(directory, key, plans[-1])
        assert hint(directory, key, plans) == plans[-1]
        for field in key:
            other = deepcopy(key)
            other[field] = "changed"
            assert hint(directory, other, plans) is None
            del other[field]
            assert hint(directory, other, plans) is None
        file, = directory.iterdir()
        saved = file.read_bytes()
        for bad in (b"{}", b"[]", b"[", saved[:len(saved)//2],
                    saved.replace(plans[-1].encode(), b"unknown-choice")):
            file.write_bytes(bad)
            assert hint(directory, key, plans) is None
        path = directory/"inputs.json"
        path.write_text(json.dumps({"schema": 1, "train": [[2]], "calibrate": [[3]],
                                    "test": [[4], [5], [6]]}))
        result = subprocess.check_output([ROOT/"tools/lispect-autotune", ROOT/"bench/solid/window.lisp",
                                          "--inputs", path, "--compiler", "/nonexistent", "--seconds", "0"])
        empty = json.loads(result)
        assert empty["selected"] == "default" and not empty["attempts"]
    print("paired policies, fixed break-even, zero and expired budgets, malformed records and all key fields passed")


if __name__ == "__main__":
    check()
