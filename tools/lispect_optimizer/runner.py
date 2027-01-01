"""Run a finite set of compiler-checked candidates on disjoint input sets."""
import argparse
from dataclasses import asdict
import json
import os
from pathlib import Path
import signal
import subprocess
from tempfile import TemporaryDirectory
from time import perf_counter_ns

from .selection import (AXIS, FLAGS, ROOT, SQUARES, TWO, WINDOW, Budget, Exhausted,
                        Policy, Statistics, amortize, cache_key, candidates, choose,
                        encode, hashed, hint, record_hint, strict_json)

SPLITS = ("train", "calibrate", "test")
CHECKS = {"pair": (TWO, "interval"), "axis": (AXIS, "axis-cache"),
          "axis-pair": (AXIS, "axis-cache"), "window": (WINDOW, "window"),
          "exact-factors": (SQUARES, "bounded-series")}


def inputs(path, feature):
    if path.stat().st_size > 65536:
        raise ValueError("input manifest too large")
    data = strict_json(path.read_bytes())
    if not isinstance(data, dict) or set(data) != {"schema", *SPLITS} or type(data["schema"]) is not int or data["schema"] != 1:
        raise ValueError("expected schema 1 with train, calibrate and test")
    seen = set()
    width = None
    for group in SPLITS:
        rows = data[group]
        if not isinstance(rows, list) or not 1 <= len(rows) <= 64:
            raise ValueError("each group needs 1..64 unique cases")
        for row in rows:
            if (not isinstance(row, list) or not 0 <= feature < len(row) <= 12
                    or any(type(v) is not int or not -(1 << 63) <= v < (1 << 63) for v in row)):
                raise ValueError("expected signed i64 arguments")
            if tuple(row) in seen or (width is not None and width != len(row)):
                raise ValueError("repeated input or inconsistent argument shape")
            width = len(row)
            seen.add(tuple(row))
    return {group: data[group] for group in SPLITS}


def run(argv, directory, budget):
    # Both the compiler and its solver/build children share this private
    # process group. A timed-out trial can never be treated as a match.
    remaining = budget.remaining()
    start = perf_counter_ns()
    with subprocess.Popen(argv, cwd=directory, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, start_new_session=True) as p:
        try:
            out, err = p.communicate(timeout=remaining)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            p.communicate()
            raise Exhausted("time")
        elapsed = (perf_counter_ns()-start)/1e6
    budget.remaining()
    if p.returncode or err:
        raise ValueError(f"unsuccessful trial ({p.returncode}), stderr sha256={hashed(err)}")
    return out, elapsed


SERIES = {SQUARES: (2,), "series.affine": (0, 1), "series.cubic": (3,)}
INTERVAL = "interval.projection"
BYTES = "bytes.table"


def evidence(row):
    checks = row.get("checks")
    if not isinstance(checks, list):
        return None
    scopes = {}
    for test in checks:
        if (not isinstance(test, dict) or not isinstance(test.get("scope"), str)
                or not isinstance(test.get("method"), str) or test["scope"] in scopes):
            return None
        scopes[test["scope"]] = (test["method"], test.get("status"))
    if row["rule"] != BYTES and scopes.pop("machine_code", None) != ("tested", "not_run"):
        return None
    return scopes


def valid_region(row, backend):
    """Validate every emitted implementation before looking for a winning site."""
    if (not isinstance(row, dict) or type(row.get("matched")) is not bool or
            type(row.get("authorized")) is not bool or type(row.get("emitted")) is not bool
            or row["authorized"] != row["emitted"] or (row["authorized"] and not row["matched"])
            or not isinstance(row.get("rule"), str) or not isinstance(row.get("region"), str)
            or not row["region"] or row.get("path") != "lispect/" + backend
            or type(row.get("rule_version")) is not int or row["rule_version"] != 1
            or not isinstance(row.get("reason"), str) or not isinstance(row.get("selected"), str)
            or row.get("numerics") != "bitexact" or row.get("executed") != "unknown"
            or row.get("decision") != ("accepted" if row["authorized"] else "fallback")):
        return False
    rule, why, choice = row["rule"], row["reason"], row["selected"]
    checks = evidence(row)
    if checks is None:
        return False
    if rule == BYTES:
        if (backend != "arm64" or row.get("arithmetic") != "unsigned-byte"
                or type(row.get("inputs_checked")) is not int):
            return False
        if not row["authorized"]:
            return (choice == "original" and not row["matched"] and row["inputs_checked"] == 0
                    and why in ("disabled", "unsupported") and not checks)
        return (choice == "table" and why == "checked" and row["inputs_checked"] == 256 and
                checks == {"application": ("exhaustive", "pass"), "lowering": ("structural", "pass")})
    if row.get("arithmetic") != "i64-wrap":
        return False
    if row["matched"] and (row.get("domain") != "signed-half-open" or row.get("order") != "ascending"
                           or type(row.get("step")) is not int or row["step"] != 1):
        return False
    if rule == "series":
        return (backend == "arm64" and not row["matched"] and choice == "original" and why == "unsupported"
                and checks == {"application": ("structural", "not_run")})
    if rule in SERIES:
        if (not row["matched"] or type(row.get("degree")) is not int or row["degree"] not in SERIES[rule]
                or row.get("agreement") is not True or row.get("effects") != "pure-total" or backend != "arm64"):
            return False
        if choice == "bounded-series":
            return (rule == SQUARES and row["authorized"] and why == "proved" and row.get("fallback") == "series"
                    and encode(row.get("guard")) == encode({"width": [1, 2147483647]})
                    and encode(row.get("obligations")) == encode({"expected": 12, "passed": 12})
                    and checks == {"rule": ("smt", "pass"), "application": ("structural", "pass")})
        return (checks == {"application": ("structural", "pass")} and
                ((row["authorized"] and choice == "series" and why == "structural") or
                 (not row["authorized"] and choice == "original" and why == "disabled")))
    if rule not in (INTERVAL, TWO, WINDOW, AXIS):
        return False
    if not row["authorized"]:
        return (choice == "original" and why in ("opt_in_required", "disabled", "unsupported")
                and checks == {"source_to_plan": ("structural", "pass" if row["matched"] else "not_run"),
                               "application": ("smt", "not_run"), "lowering": ("structural", "not_run")})
    expected = 4 if rule == WINDOW else 9
    guard = ({"row": "0<=i<n", "width": "w>0", "residual": "original"} if rule == WINDOW else
             {"bits": [1, 9], "parameters": [-256, 256]})
    if (why != "proved" or encode(row.get("guard")) != encode(guard)
            or encode(row.get("obligations")) != encode({"expected": expected, "passed": expected})
            or checks != {"source_to_plan": ("structural", "pass"), "application": ("smt", "pass"),
                          "lowering": ("structural", "pass")}):
        return False
    if rule == AXIS:
        return (backend == "arm64" and row.get("axis") == "x" and choice == "axis-cache"
                and type(row.get("table_bytes")) is int and row["table_bytes"] == 2048
                and type(row.get("minimum_side")) is int and row["minimum_side"] == 4
                and row.get("base_rule") in (TWO, INTERVAL))
    return choice == ("window" if rule == WINDOW else "interval")


def approved(name, rows, control=None, backend="arm64"):
    if name not in FLAGS or backend not in ("arm64", "c") or not isinstance(rows, list) or not rows:
        return False
    if (not all(valid_region(row, backend) for row in rows)
            or len({row["region"] for row in rows}) != len(rows)):
        return False
    if name == "default":
        return all(not row["authorized"] or row["selected"] in ("series", "interval", "table")
                   and row["rule"] not in (TWO, WINDOW, AXIS) for row in rows)
    if not approved("default", control, backend=backend) or len(control) != len(rows):
        return False
    disabled = {"original": INTERVAL, "loop": SQUARES, "concat": BYTES}
    matched = False
    for row, source in zip(rows, control):
        if row["region"] != source["region"]:
            return False
        if encode(row) == encode(source):
            continue
        # An unrelated fallback may be reported by the frontend, but a
        # newly authorized implementation must match this exact source.
        if name in disabled:
            target = disabled[name]
            if (row["rule"] == source["rule"] == target and source["matched"] and source["authorized"]
                    and not row["authorized"] and row["reason"] == "disabled"
                    and row["matched"] == (name == "loop")):
                if name == "original" and encode(row.get("obligations")) != encode({"expected": 9, "passed": 0}):
                    return False
                matched = True
            elif row["authorized"] or source["authorized"]:
                return False
        elif row["authorized"]:
            rule, choice = CHECKS[name]
            origin = (TWO if name == "axis-pair" else INTERVAL) if rule == AXIS else rule
            if (row["rule"] != rule or row["selected"] != choice or not source["matched"]
                    or source["rule"] != origin or (rule == AXIS and row["base_rule"] != origin)
                    or (rule == SQUARES and source["selected"] != "series")):
                return False
            matched = True
        elif source["authorized"]:
            return False
    return matched


def compile_trial(compiler, source, name, directory, backend, budget, report):
    flags = ["--"+backend, *FLAGS[name]]
    exe = directory/name
    path = directory/(name+".json")
    # One byte per token is a conservative bound on source syntax nodes.
    # Count generated option terms too. Compiler-local DAG limits still apply.
    cost = source.stat().st_size + len(flags)
    budget.reserve("candidate", cost)
    row = {"id": name, "flags": flags, "source_node_bound": cost, "status": "incomplete"}
    report["attempts"].append(row)
    _, elapsed = run([compiler, "build", *flags, "--opt-report", path, source, "-o", exe],
                     directory, budget)
    info = strict_json(path.read_bytes())
    if not isinstance(info, dict) or type(info.get("schema")) is not int or info["schema"] != 1:
        raise ValueError("missing versioned compiler decisions")
    regions = info.get("regions")
    row.update(build_ms=elapsed, regions=regions, binary_sha256=hashed(exe.read_bytes()))
    control = None if name == "default" else report["attempts"][0]["regions"]
    authorized = approved(name, regions, control, backend)
    if authorized and "proposal" in report:
        # An authorization for another fold in this module is insufficient.
        index = report["proposal"]["region"]
        authorized = approved(name, [regions[index]], [control[index]], backend)
    if not authorized:
        if name == "default":
            raise ValueError("invalid control decision")
        row["status"] = "not_authorized"
        return None
    if any(prior.get("binary_sha256") == row["binary_sha256"] and prior["status"] == "checked"
           for prior in report["attempts"][:-1]):
        row["status"] = "duplicate"
        return None
    budget.reserve("measurement")
    row["status"] = "checked"
    return regions


def measure(group, rows, names, work, rounds, budget, report):
    # One warmup per input and per binary, checked before the timed rounds.
    expected = []
    first = {name: [] for name in names}
    for row in rows:
        for name in names:
            out, ms = run([work/name, *map(str, row)], work, budget)
            if name == "default":
                expected.append(out)
            elif out != expected[-1]:
                raise ValueError(f"mismatched warmup in {name} on {group} input {len(expected)-1}")
            first[name].append(ms)
    raw = {name: [[] for _ in rows] for name in names}
    orders = []
    for i in range(rounds):
        k = (i//2) % len(names)
        order = names[k:] + names[:k]
        if i % 2:
            order.reverse()
        orders.append(order)
        for j, row in enumerate(rows):
            for name in order:
                out, ms = run([work/name, *map(str, row)], work, budget)
                if out != expected[j]:
                    raise ValueError(f"mismatch in {name} on {group} input {j}, round {i}")
                raw[name][j].append(ms)
    report["measurements"][group] = dict(first_ms=first, raw_ms=raw, order=orders,
                                         answers=[hashed(y) for y in expected])
    return Statistics(rows, raw)


def tuning(options, budget, report, work):
    source = options.source.resolve(strict=True)
    compiler = options.compiler.resolve(strict=True)
    groups = inputs(options.inputs, options.feature)
    key = cache_key(compiler, source.read_bytes(), options.backend, list(groups.values()), options.feature)
    key.update(runner=hashed(Path(__file__).read_bytes()), rounds=options.rounds)
    report.update(key=key, input_sha256=hashed(encode(groups)), rounds=options.rounds)
    control = compile_trial(compiler, source, "default", work, options.backend, budget, report)
    names = ["default"]
    plans = candidates(control, options.backend)
    if options.proposals:
        from .proposals import read_responses, replay
        items = read_responses(options.proposals)
        key.update(history=hashed(encode(items)), reviewer=hashed(Path(__file__).with_name("proposals.py").read_bytes()))
        review = replay(items, control, plans[1:], budget)
        report["proposal"] = review
        if review["trial"] is None:
            report["reason"] = "no_checked_proposal"
            return
        plans = ["default", review["trial"]]
    priority = hint(options.cache, key, plans[1:])
    if priority:
        plans.remove(priority)
        plans.insert(1, priority)
    report.update(cache_hint=priority, enumeration=plans)
    for name in plans[1:]:
        if budget.timed == budget.measurements:
            report["cutoff"] = "measurement limit"
            break
        try:
            regions = compile_trial(compiler, source, name, work, options.backend, budget, report)
        except Exhausted as e:
            if str(e) != "candidate or node limit":
                raise
            report["cutoff"] = str(e)
            break
        if regions is not None:
            names.append(name)
    if len(names) == 1:
        report["reason"] = "no_checked_alternative"
        return

    def timed(group):
        return measure(group, groups[group], names, work, options.rounds, budget, report)

    train = timed("train")
    plans = train.train(options.feature, budget.iterations)
    calibration = timed("calibrate")
    frozen = choose(calibration, plans)
    report.update(policies=list(map(asdict, plans)), proposed=asdict(frozen))
    start = perf_counter_ns()
    for _ in range(1024):
        for row in groups["calibrate"]:
            frozen.pick(row)
    dispatch = (perf_counter_ns()-start) / (1024*len(groups["calibrate"])*1e6)
    # Search includes setup, compilation and proving except for the default
    # build one would have paid for anyway. Never charge held-out validation.
    setup = max(0., (budget.clock()-budget.start)*1e3-report["attempts"][0]["build_ms"])
    held_out = timed("test")
    stats = held_out.summary(frozen)
    compare = stats["vs_default"]
    n = len(held_out.rows)
    needed = amortize(compare["control"]["median"]/n, compare["candidate"]["median"]/n,
                      dispatch, setup)
    for trial in report["attempts"]:
        if trial["status"] == "checked" and hashed((work/trial["id"]).read_bytes()) != trial["binary_sha256"]:
            raise ValueError("executable changed during timing")
    if hashed(source.read_bytes()) != key["source"] or hashed(compiler.read_bytes()) != key["checker"]:
        raise ValueError("source or compiler changed during timing")
    budget.remaining()
    # A fixed winner is useful offline, but a new selector must also beat
    # the best fixed choice on the withheld data. Only suggest it here.
    effective = (options.rounds >= 24 and stats["beats_fixed"] and compare["ratio"] <= .95
                 and compare["ci95"][1] < 1)
    deployable = effective and needed is not None and (options.calls or 0) >= needed
    report.update(functional="PASS", performance="PASS" if effective else "FAIL", test=stats,
                  search_ms=setup, dispatch_ms=dispatch, break_even_calls=needed, calls=options.calls,
                  reason="measured" if deployable else "insufficient_improvement" if not effective else "amortization",
                  selected=asdict(frozen) if deployable else "default")
    try:
        report["cache_saved"] = record_hint(options.cache, key, calibration.best_fixed())
    except OSError:
        report["cache_saved"] = False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--inputs", type=Path, required=True, help="trusted integer CLI cases in JSON")
    default_compiler = ROOT/"lispect" if (ROOT/"lispect").is_file() else ROOT/"target/arm64/lispect"
    parser.add_argument("--compiler", type=Path, default=default_compiler)
    parser.add_argument("--backend", choices=["arm64", "c"], default="arm64")
    parser.add_argument("--feature", type=int, default=0, help="integer argument used to split workloads")
    parser.add_argument("--cache", type=Path, help="private directory for non-authoritative hints")
    parser.add_argument("--proposals", type=Path, help="offline JSON suggestions, up to three corrections")
    parser.add_argument("--calls", type=int, help="expected future invocations")
    parser.add_argument("--rounds", type=int, default=24)
    for key, cap in (("candidates", 64), ("measurements", 8), ("nodes", 4096),
                     ("seconds", 30), ("iterations", 4)):
        parser.add_argument("--"+key, type=float if key == "seconds" else int, default=cap)
    options = parser.parse_args()
    if not 2 <= options.rounds <= 256 or options.rounds % 2 or (options.calls is not None and options.calls < 1):
        parser.error("expected positive calls and 2..256 even rounds")
    try:
        budget = Budget(candidates=options.candidates, measurements=options.measurements, nodes=options.nodes,
                        seconds=options.seconds, iterations=options.iterations)
    except ValueError as e:
        parser.error(str(e))
    report = dict(schema=1, attempts=[], measurements={}, selected="default", default_enabled=False,
                  functional="NOT_RUN", performance="NOT_RUN")
    rc = 0
    try:
        budget.remaining()
        with TemporaryDirectory(prefix="lispect-autotune-") as tmp:
            tuning(options, budget, report, Path(tmp))
    except Exhausted as e:
        report.update(reason="budget_"+str(e), selected="default")
    except (OSError, ValueError, RecursionError, TypeError, KeyError) as e:
        report.update(reason=str(e), functional="FAIL", selected="default")
        rc = 1
    report["budget"] = dict(tried=budget.tried, timed=budget.timed, nodes=budget.used,
                            elapsed_ms=(budget.clock()-budget.start)*1e3)
    print(json.dumps(report, indent=2, allow_nan=False))
    return rc
