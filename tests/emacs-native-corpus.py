"""Replay a configured Emacs C/Objective-C import using saved Clang IR only."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
import re
import runpy
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]
IMPORT = runpy.run_path(str(ROOT / "tools/native-unit.py"))
REBUILD = runpy.run_path(str(ROOT / "tools/emacs-rebuild.py"))


def replay(tool, units, jobs, opt=None):
    stamp = sha256(tool.read_bytes()).digest()
    names = REBUILD["objects"](units)
    expected = {Path(obj).with_suffix(".ll").name for obj in names}
    if {p.name for p in units.glob("*.ll") if not p.name.endswith(".native.ll")} != expected:
        raise ValueError("Saved IR and configured object manifest disagree")
    start = time.monotonic()

    def check(name):
        source = units / Path(name).with_suffix(".ll")
        original = source.read_bytes()
        header = re.search(rb'^source_filename = "([^"]+)"$', original, re.M)
        if not header or Path(header[1].decode()).name not in (source.stem + ".c", source.stem + ".m"):
            raise ValueError(f"Wrong translation unit for {name}")
        code, effects, lowered = IMPORT["import_native"](tool, original, source)
        for suffix, data in ((".lisp", code), (".tsv", effects.encode()), (".native.ll", lowered.encode())):
            if data != source.with_suffix(suffix).read_bytes():
                raise ValueError(f"Output mismatch for {source.stem}{suffix}")
        if name == "eval.o":
            # The project compiler additionally attaches the closure dispatcher.
            lowered = subprocess.check_output([tool, "-", ROOT / "emacs/closure-dispatch.lisp"],
                                               input=code).decode()
            if "call { ptr, i64 } @lp_try_closure(" not in lowered:
                raise ValueError("Missing native closure edge")
        if opt:
            subprocess.run([opt, "-passes=verify", "-disable-output", "-"],
                           input=lowered.encode(), check=True)
        return header[1].endswith(b".m"), effects

    with ThreadPoolExecutor(max_workers=jobs) as pool:
        results = list(pool.map(check, names))
    report = "".join(rows for _, rows in results)
    if report != (units / "manifest.tsv").read_text() or names != REBUILD["objects"](units):
        raise ValueError("Native manifest or registration order changed")
    if stamp != sha256(tool.read_bytes()).digest():
        raise ValueError("Compiler changed during replay")
    objc = sum(flag for flag, _ in results)
    print(f"Verified {len(names)-objc} C and {objc} Objective-C units, {len(report.splitlines())} functions "
          f"in {time.monotonic()-start:.2f}s from saved IR")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tool", type=Path)
    parser.add_argument("units", type=Path)
    parser.add_argument("--opt", type=Path)
    parser.add_argument("-j", type=int, default=4)
    args = parser.parse_args()
    if not 1 <= args.j <= 64:
        parser.error("jobs must be 1..64")
    replay(args.tool.resolve(), args.units.resolve(), args.j, args.opt)
