"""Check native artifact identity and time two signed Lispect builds in batch."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
from statistics import median
import subprocess
import tempfile


def validated(work):
    receipt = json.loads((work / "emacs-build.json").read_text())
    build = work / "compiled/build"
    app = Path(receipt["installed"])
    exe = app / "Contents/MacOS/Emacs"
    subprocess.run(["codesign", "--verify", "--strict", app], check=True)
    rows = json.loads((build / "native.json").read_text())
    if not rows or not (work / "compiled/native.complete").is_file():
        raise ValueError(f"incomplete build: {work}")
    objects = {}
    for key, row in rows.items():
        digest = sha256((build / key).read_bytes()).hexdigest()
        if digest != row["object"]:
            raise ValueError(f"object changed: {key}")
        objects[key] = (row["ir"], digest)
    code = subprocess.check_output(["otool", "-s", "__TEXT", "__text", exe]).splitlines()[2:]
    if not code:
        raise ValueError(f"no executable section: {exe}")
    return exe, objects, sha256(b"\n".join(code)).hexdigest(), receipt["source_hash"]


EXPR = r'''(let ((gc-cons-threshold most-positive-fixnum)
                 (case-fold-search nil))
  (with-temp-buffer
    (dotimes (i 25000) (insert "TODO 123 alpha beta\n"))
    (let ((a (how-many "TODO [0-9]+" (point-min) (point-max)))
          (b (count-words (point-min) (point-max))))
      (unless (and (= a 25000) (= b 100000)) (error "Incorrect warmup"))
      (garbage-collect)
      (let ((start (current-time)))
        (dotimes (i 4)
          (unless (= (how-many "TODO [0-9]+" (point-min) (point-max)) a)
            (error "Search mismatch")))
        (princ (float-time (time-subtract (current-time) start))))
      (princ " ")
      (let ((start (current-time)))
        (dotimes (i 4)
          (unless (= (count-words (point-min) (point-max)) b) (error "Count mismatch")))
        (princ (float-time (time-subtract (current-time) start)))))))'''


def sample(exe, home):
    env = {k: v for k, v in os.environ.items() if not k.startswith(("EMACS", "LISPECT", "XDG_"))}
    env.update(HOME=home, LC_ALL="C")
    times = subprocess.check_output([exe, "-Q", "--batch", "--eval", EXPR], env=env, text=True)
    search, count = (float(value) * 250 for value in times.split())
    return {"search_ms": search, "count_ms": count}


def compare(before, after, pairs):
    a, b = validated(before), validated(after)
    if a[3] != b[3]:
        raise ValueError("different Emacs source revisions")
    if a[1] != b[1] or a[2] != b[2]:
        raise ValueError("IR, native objects or linked text differ; inspect before interpreting timings")
    rows = {"before": [], "after": []}
    with tempfile.TemporaryDirectory() as home:
        for i in range(pairs):
            order = [("before", a[0]), ("after", b[0])]
            for name, exe in (order if i % 2 == 0 else reversed(order)):
                rows[name].append(sample(exe, home))
    stats = {name: {key: median(row[key] for row in values) for key in values[0]}
             for name, values in rows.items()}
    return {"same_native_objects": len(a[1]), "text_sha256": a[2], "median": stats, "samples": rows}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--pairs", type=int, default=10)
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error("--pairs must be positive")
    print(json.dumps(compare(args.before, args.after, args.pairs), indent=2))
