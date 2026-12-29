"""Inspect a native Emacs build without running compilers or creating outputs."""
import argparse
from collections import Counter
import json
from pathlib import Path
import runpy

ROOT = Path(__file__).resolve().parent.parent
KIT = runpy.run_path(str(ROOT / "tools/emacs-kit.py"))
REBUILD = KIT["REBUILD"]
digest, key = REBUILD["digest"], REBUILD["key"]


def inputs(kit, build, runtime=None):
    # unit_jobs also publishes objects.txt. Read just the manifest here.
    for group in ("core", "gnu", "helpers"):
        edge = (runtime or ROOT / "emacs") / "closure-dispatch.lisp" if group == "core" else None
        names = REBUILD["objects"](kit / group)
        for name, sources, _, links in REBUILD["unit_sources"](kit / group, names, edge):
            obj = build / group / name
            yield obj, obj.with_suffix(".native.ll"), sources, links
    for task in KIT["port_jobs"](kit, build / "core", runtime):
        yield task.obj, task.output, task.sources, task.links


def classify(row, version, obj, output, sources, verify, links=None):
    try:
        source = REBUILD["job_key"](version, sources, links)
    except FileNotFoundError as exc:
        return "missing-input", str(exc.filename)
    if not row:
        return "preflight", "no cache entry"
    changed = row.get("source") != source
    for path, field, action in [(output, "ir", "preflight"), (obj, "object", "compile")]:
        if not row.get(field) or not path.is_file() or not path.stat().st_size:
            return "preflight" if changed else action, f"missing or empty {path.name}"
        if verify and digest(path) != row[field]:
            return "preflight" if changed else action, f"content changed in {path.name}"
    if changed:
        return "preflight", "input or frontend changed"
    return "candidate", ""


def plan(kit, work, verify=False):
    config = json.loads((kit / "kit.json").read_text())
    if config["format"] != KIT["FORMAT"]:
        raise ValueError("incompatible Emacs kit")
    runtime = KIT["runtime_inputs"](kit, config)
    build = work / "build"
    state = build / "native.json"
    cache = json.loads(state.read_text()) if state.is_file() else {}
    version = REBUILD["frontend_key"]([KIT["BIN"] / "lispect-unit", KIT["BIN"] / "lispect-core",
                                       Path(KIT["__file__"])])
    counts = Counter()
    seen = set()
    for obj, output, sources, links in inputs(kit, build, runtime):
        label = str(obj.relative_to(build))
        if label in seen:
            raise ValueError(f"duplicate native output {label}")
        seen.add(label)
        action, detail = classify(cache.get(label), version, obj, output, sources, verify, links)
        counts[action] += 1
        if detail:
            print(action, label, detail, sep="\t")
    for label in sorted(cache.keys() - seen):
        print("removed", label, sep="\t")
    print(f"{len(seen)} native modules, {counts['candidate']} reuse candidates, "
          f"{counts['preflight']} to recheck, {counts['compile']} to recompile, "
          f"{counts['missing-input']} missing inputs")
    print("Compared available cached outputs by hash." if verify else
          "Output hashes not checked. Use --verify for a full read.")
    print("Backend settings, linking and Elisp are outside this estimate.")
    if (work / "native.complete").exists():
        print("Published work tree. In-place native rebuild is disabled.")
    return counts


if __name__ == "__main__":
    cli = argparse.ArgumentParser(prog="lispect emacs plan-native", description=__doc__)
    cli.add_argument("kit", type=Path)
    cli.add_argument("work", type=Path)
    cli.add_argument("--verify", action="store_true", help="also hash the IR, assembly and object files")
    args = cli.parse_args()
    try:
        counts = plan(args.kit.resolve(), args.work.resolve(), args.verify)
    except (ValueError, OSError, KeyError) as exc:
        cli.error(str(exc))
    if counts["missing-input"]:
        raise SystemExit(1)
