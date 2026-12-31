"""Rotate an existing GNU Emacs, a Lispect app and that app with a new editor ELN."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import runpy
from statistics import median
import subprocess
import tempfile

EXPR = runpy.run_path(str(Path(__file__).with_name("compare-builds.py")))["EXPR"]
CHECK = """(progn
  (unless (equal emacs-version "31.1.90") (error "Unexpected version"))
  (dolist (name '(how-many count-words))
    (let ((fn (symbol-function name)))
      (unless (native-comp-function-p fn) (error "Not native: %s" name))
      (when (getenv "LISPECT_EDITOR_ELN")
        (unless (file-equal-p (getenv "LISPECT_EDITOR_ELN")
                              (native-comp-unit-file (subr-native-comp-unit fn)))
          (error "Wrong implementation: %s" name))))))"""
# The original four-repetition trial raises the GC threshold. Also run
# a longer series at the editor's usual threshold, including any GC pauses.
NORMAL = """(let ((case-fold-search nil))
  (with-temp-buffer
    (dotimes (i 25000) (insert "TODO 123 alpha beta\\n"))
    (garbage-collect)
    (let ((start (current-time)))
      (dotimes (i 32)
        (unless (= (count-words (point-min) (point-max)) 100000)
          (error "Wrong count")))
      (princ " ")
      (princ (float-time (time-subtract (current-time) start))))))"""


def sample(exe, module, home):
    env = {k: v for k, v in os.environ.items() if not k.startswith(("EMACS", "LISPECT", "XDG_"))}
    env.update(HOME=home, LC_ALL="C")
    cmd = [exe, "-Q", "--batch"]
    if module:
        env["LISPECT_EDITOR_ELN"] = str(module)
        cmd.extend(["-l", module])
    out = subprocess.check_output([*cmd, "--eval", CHECK, "--eval", EXPR, "--eval", NORMAL],
                                  env=env, text=True, timeout=30)
    search, count, normal = map(float, out.split())
    return {"search_ms": search * 250, "count_ms": count * 250,
            "count_default_gc_ms": normal * 1000 / 32}


def compare(standard, lispect, module, rounds):
    programs = {"standard": (standard, None), "lispect": (lispect, None),
                "lispect_updated": (lispect, module)}
    if standard.samefile(lispect):
        raise ValueError("Expected two different existing executables")
    subprocess.run(["codesign", "--verify", "--strict", module], check=True)
    paths = dict(standard=standard, lispect=lispect, module=module)
    hashes = {k: sha256(p.read_bytes()).hexdigest() for k, p in paths.items()}
    rows = {k: [] for k in programs}
    with tempfile.TemporaryDirectory() as temp:
        for key, pair in programs.items():
            sample(*pair, temp)
        order = list(programs)
        for _ in range(rounds):
            for key in order:
                rows[key].append(sample(*programs[key], temp))
            order = order[1:] + order[:1]
    if any(sha256(p.read_bytes()).hexdigest() != hashes[k] for k, p in paths.items()):
        raise ValueError("Program or ELN changed during measurement")
    return {"version": "31.1.90", "sha256": hashes, "rounds": rounds,
            "median_ms": {k: {metric: median(row[metric] for row in trial)
                              for metric in trial[0]} for k, trial in rows.items()},
            "samples": rows}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("standard", type=Path, help="standard Emacs executable")
    parser.add_argument("lispect", type=Path, help="signed Lispect app")
    parser.add_argument("module", type=Path, help="Lispect editor ELN for this app's ABI")
    parser.add_argument("--rounds", type=int, default=12)
    args = parser.parse_args()
    if args.rounds < 3 or args.rounds % 3:
        parser.error("use a positive multiple of three for balanced rotation")
    subprocess.run(["codesign", "--verify", "--strict", args.lispect], check=True)
    result = compare(args.standard.resolve(strict=True),
                     (args.lispect / "Contents/MacOS/Emacs").resolve(strict=True),
                     args.module.resolve(strict=True), args.rounds)
    print(json.dumps(result, indent=2))
