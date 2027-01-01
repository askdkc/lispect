"""Recompute wall and server statistics from complete, paired query rounds."""
import argparse
import json
from pathlib import Path
from statistics import geometric_mean, median

from optimizer_stats import number, paired, samples

GROUPS = dict(exact=12, prefix=12, fulltext=12, combined=6)


def fields(mapping, names):
    if not isinstance(mapping, dict) or set(mapping) != set(names):
        raise ValueError("missing or additional measurement fields")
    return mapping


def validate(data):
    if not isinstance(data, dict) or not isinstance(data.get("builds"), dict):
        raise ValueError("missing build identities")
    builds = data["builds"]
    n = data.get("rounds")
    if (not {"clang", "lispect"} <= builds.keys() or type(n) is not int or n < 1
            or data.get("cache_limit") != 0 or data.get("warmup_batches_per_case") != 1):
        raise ValueError("incomplete run, wrong warmup or caching enabled")
    for group, check in fields(data.get("checks"), GROUPS).items():
        count = GROUPS[group]
        if (not isinstance(check, dict) or check.get("queries") != count
                or not isinstance(check.get("hits"), list) or len(check["hits"]) != count
                or any(type(v) is not int or v < 0 for v in check["hits"])
                or not sum(check["hits"])):
            raise ValueError("invalid query count or hits in " + group)
    for key in ("batch_ms", "server_batch_ms"):
        for build in fields(data.get(key), builds).values():
            for times in fields(build, GROUPS).values():
                samples(times, n)
    for value in fields(data.get("load_and_flush_ms"), builds).values():
        number(value)
    if "load_samples_ms" in data or "load_rounds" in data:
        count = data.get("load_rounds")
        if type(count) is not int or count < 1:
            raise ValueError("invalid load sample count")
        for name, values in fields(data.get("load_samples_ms"), builds).items():
            if median(samples(values, count)) != data["load_and_flush_ms"][name]:
                raise ValueError("inconsistent load time")


def comparisons(by_build, control):
    totals = {name: [sum(row) for row in zip(*(times[g] for g in GROUPS))]
              for name, times in by_build.items()}
    base = by_build[control]
    result = {}
    for name, times in by_build.items():
        if name == control:
            continue
        row = paired(totals[control], totals[name])
        row["groups"] = {g: paired(base[g], times[g]) for g in GROUPS}
        ratios = [item["ratio"] for item in row["groups"].values()]
        row["geometric_mean"] = geometric_mean(ratios) if min(ratios) > 0 else None
        delta = {g: sum(times[g])-sum(base[g]) for g in GROUPS}
        # A signed fraction of the aggregate gap, never a profile share.
        row["fulltext_combined_fraction"] = ((delta["fulltext"]+delta["combined"])
                                              / sum(delta.values()) if sum(delta.values()) else None)
        result[name] = row
    return result


def summarize(data, control="clang"):
    validate(data)
    if control not in data["builds"]:
        raise ValueError("selected control absent")
    return dict(control=control, responses_per_build=data["rounds"] * sum(GROUPS.values()),
                load_and_flush_ms=data["load_and_flush_ms"],
                batch_ms=comparisons(data["batch_ms"], control),
                server_batch_ms=comparisons(data["server_batch_ms"], control))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("json", type=Path)
    parser.add_argument("--control", default="clang", help="clang, before or another measured build")
    args = parser.parse_args()
    print(json.dumps(summarize(json.loads(args.json.read_text()), args.control),
                     indent=2, allow_nan=False))
