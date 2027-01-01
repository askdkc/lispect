"""Offline proposal replay and an actual compiled counterexample."""
from copy import deepcopy
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT/"tools"))
from lispect_optimizer.proposals import replay, read_responses
from lispect_optimizer.selection import Budget

GOOD = {"schema": 1, "region": "r0", "rule": "window.residual",
        "parameters": {"index": "j", "upper": "i", "width": "w"},
        "requires": ["positive-width", "stable-inputs"], "retain": ["same-document"]}
REGIONS = [{"region": "function-0/fold-0", "rule": "window.residual",
            "matched": True, "arithmetic": "i64-wrap", "domain": "signed-half-open",
            "step": 1, "order": "ascending"}]
BOUNDS = {"lo": ["max", 0, ["+", ["-", "i", "w"], 1]], "hi": ["+", "i", 1]}


def check():
    def replay_once(items, **kwargs):
        return replay(items, REGIONS, ["default", "window"], Budget(**kwargs))

    ok = dict(GOOD, bounds=BOUNDS)
    bad = dict(GOOD, bounds=dict(BOUNDS, lo=["max", 0, ["-", "i", "w"]]))
    packet = [bad, deepcopy(bad), dict(GOOD, retain=[]), ok]
    result = replay_once(packet)
    assert result == replay_once(packet)
    assert [r["status"] for r in result["attempts"]] == [
        "counterexample", "duplicate", "counterexample", "checked"]
    assert result["trial"] == "window" and result["region"] == 0
    wrong = [
        (dict(GOOD, schema=True), "invalid"),
        (dict(GOOD, region="r1"), "invalid"),
        (dict(GOOD, region=["r0"]), "invalid"),
        (dict(GOOD, rule="unsupported"), "invalid"),
        (dict(GOOD, command="echo hello"), "invalid"),
        (dict(GOOD, parameters=dict(GOOD["parameters"], width="bad")), "invalid"),
        (dict(GOOD, requires=GOOD["requires"]+["nonpositive-width"]), "inconsistent"),
        (dict(GOOD, requires=["positive-width"]), "unproved_precondition"),
        (dict(GOOD, requires=GOOD["requires"]+["contiguous-ids"]), "unproved_precondition"),
        (dict(GOOD, retain=[]), "counterexample"),
        (dict(GOOD, parameters=dict(GOOD["parameters"], width="n")), "counterexample"),
        (dict(GOOD, bounds=dict(BOUNDS, hi=["+", "i", "w"])), "counterexample"),
        (dict(GOOD, bounds=dict(BOUNDS, hi=["+", "i", True])), "invalid"),
        (dict(GOOD, bounds=dict(BOUNDS, hi=["call", 0, 1])), "invalid"),
        (dict(GOOD, bounds=dict(BOUNDS, hi=["+", "j", "i"])), "invalid"),
        (dict(GOOD, bounds=dict(BOUNDS, lo="i)(exit)")), "invalid"),
        (dict(GOOD, bounds=dict(BOUNDS, hi="x"*5000)), "invalid"),
    ]
    deep = "i"
    for _ in range(10):
        deep = ["+", deep, 1]
    wrong.append((dict(GOOD, bounds=dict(BOUNDS, hi=deep)), "invalid"))
    for item, status in wrong:
        review = replay_once([item])
        assert review["trial"] is None and review["attempts"][0]["status"] == status, (item, review)
    exhausted = replay_once([bad]*4+[GOOD])
    assert len(exhausted["attempts"]) == 4 and not exhausted["trial"]
    assert not replay_once([GOOD], iterations=0)["attempts"]
    assert not replay_once([GOOD], nodes=1)["trial"]
    assert not replay_once([GOOD], seconds=0)["attempts"]
    alternate = deepcopy(REGIONS)
    alternate[0]["matched"] = False
    assert not replay([GOOD], alternate, ["window"], Budget())["trial"]
    old = os.environ["PATH"]
    try:
        os.environ["PATH"] = "/nonexistent"
        assert replay_once([ok])["attempts"][0]["status"] == "unknown"
    finally:
        os.environ["PATH"] = old
    print("offline replay, counterexamples, duplicates, unavailable solver, 3 repair limit and",
          len(wrong), "invalid proposals passed")


def actual(lp):
    with TemporaryDirectory(prefix="lispect-replay-") as tmp:
        file = Path(tmp)/"responses.json"
        file.write_text(json.dumps([dict(GOOD, retain=[]), GOOD]))
        assert read_responses(file)[1] == GOOD
        data = Path(tmp)/"inputs.json"
        data.write_text(json.dumps({"schema": 1, "train": [[3, 2, 3, 4, 0]],
                                    "calibrate": [[11, 8, 7, 31, 0]],
                                    "test": [[2, 1, 2, 9, 1], [8, 7, 3, 0, 6], [5, 4, 2, 47, -1]]}))
        code = (ROOT/"bench/solid/window.lisp").read_text()
        for i, text in enumerate([code, code.replace("visible", "column-mask")
                                 .replace("(<= j row)", "(>= row j)").replace("width", "span")]):
            src = Path(tmp)/f"case{i}.lisp"
            src.write_text(text)
            assert subprocess.check_output([lp, "run", "--arm64", src, "3", "2", "3", "4", "0"]) == b"5\n"
            actual = subprocess.check_output([ROOT/"tools/lispect-autotune", src, "--compiler", lp,
                                              "--inputs", data, "--proposals", file, "--rounds", "2"])
            result = json.loads(actual)
            assert result["proposal"]["trial"] == "window" and result["functional"] == "PASS"
            assert result["attempts"][1]["regions"][0]["authorized"]
            assert not result["default_enabled"]
        print("replayed missing-ID counterexample and two real compiler authorizations")


if __name__ == "__main__":
    check()
    if len(sys.argv) > 1:
        actual(Path(sys.argv[1]).resolve(strict=True))
