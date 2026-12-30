"""Compile a verified project's complete ELN corpus with no executable search path."""
import argparse
import concurrent.futures
import json
import os
from pathlib import Path
import subprocess
import time

cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument("compiler", type=Path)
cli.add_argument("build", type=Path)
cli.add_argument("abi", type=Path)
cli.add_argument("output", type=Path)
cli.add_argument("-j", "--jobs", type=int, default=4)
cli.add_argument("--resume", action="store_true")
a = cli.parse_args()
compiler, build, abi, output = [p.resolve() for p in (a.compiler, a.build, a.abi, a.output)]
programs = build / "lispect-elisp"
units = json.loads((build / "preflight/compiled.json").read_text())
assert units and 1 <= a.jobs <= 12
output.mkdir(exist_ok=a.resume)
groups = []
seen = set()
for folder in ("preloaded", "lispect"):
    dest = output / folder
    dest.mkdir(exist_ok=a.resume)
    group = []
    for name in units:
        source = programs / Path(name).with_suffix(".lisp")
        if (folder == "preloaded") != (source.parent == programs):
            continue
        binary = dest / source.with_suffix(".eln").name
        assert binary not in seen and source.is_file()
        seen.add(binary)
        helper = programs / "inline.lisp" if folder == "preloaded" else source.with_suffix(".inline.lisp")
        if not a.resume or not binary.is_file():
            group.append((source, binary, "--inline=" + str(helper) if helper.is_file() else "-"))
    group.sort(key=lambda g: g[0].stat().st_size, reverse=True)
    # Bound each batch independently of the number of CPU workers.
    while group:
        limit = 1 if folder == "preloaded" or group[0][0].stat().st_size >= 512000 else 8
        groups.append(("eln-preload" if folder == "preloaded" else "eln-library-batch", group[:limit]))
        group = group[limit:]


def compile_one(task):
    mode, group = task
    errors = []
    while group:
        args = [compiler, mode]
        if mode == "eln-preload":
            source, dest, helper = group[0]
            args.extend([source, dest, "--emacs=--profile-stdin", helper])
        else:
            args.append("--profile-stdin")
            for source, dest, helper in group:
                args.extend([source, dest, helper if helper != "-" else source.parent])
        proc = subprocess.run(args, input=abi.read_text(), env=dict(os.environ, PATH="/nonexistent"),
                              capture_output=True, text=True)
        count = len(proc.stdout.splitlines())
        assert count <= len(group)
        for item, row in zip(proc.stdout.splitlines(), group):
            assert item.startswith(str(row[0]) + "\t") and row[1].stat().st_size > 0
        if proc.returncode:
            if count >= len(group):
                raise ValueError(proc.stderr)
            errors.append((group[count][0].name, proc.returncode, proc.stderr[:280]))
            print("error", errors[-1], flush=True)
            group = group[count+1:]
        else:
            assert count == len(group)
            group = []
    return errors


start = time.perf_counter()
print("units",len(seen),"jobs",len(groups),flush=True)
failures = []
with concurrent.futures.ThreadPoolExecutor(a.jobs) as pool:
    for rows in pool.map(compile_one, groups):
        failures.extend(rows)
print(len(seen), "units", len(failures),"failures",time.perf_counter()-start,"seconds")
assert not failures
assert all(p.is_file() for p in seen)
