"""Profile the main thread of an existing Darwin Emacs. Never build or install an editor."""
import argparse
from bisect import bisect_right
from collections import Counter
import json
from pathlib import Path
import re
import runpy
import subprocess
import tempfile

RUNTIME = runpy.run_path(str(Path(__file__).with_name("whole-runtime.py")))
TASKS = "hash parse bytecode gc read json sort utf8 keyboard navigate".split()


def symbols(path):
    text = subprocess.check_output(["nm", "-an", path], stderr=subprocess.DEVNULL, text=True)
    return {name: int(pc, 16) for pc, name in re.findall(r"^([0-9a-f]+) [Tt] (.+)$", text, re.M)}


def local_symbols(exe, work):
    # The linker omits private names from the installed symbol table.
    # Locate each object's text using its exported anchors.
    exported = symbols(exe)
    table = {v: k for k, v in exported.items()}
    objects = list((work / "objects/core").glob("*.o"))
    if not objects:
        raise ValueError("missing matching Lispect object cache")
    for obj in objects:
        names = symbols(obj)
        offsets = Counter(exported[k] - pc for k, pc in names.items() if k in exported)
        if offsets:
            offset = offsets.most_common(1)[0][0]
            for k, pc in names.items():
                if k.startswith("_"):
                    table[offset + pc] = k
    return table


def summarize(sample, table):
    keys = sorted(table)
    slide = int(re.search(r"Load Address: +0x([0-9a-f]+)", sample)[1], 16) - 2**32
    stack = []
    counts = Counter()
    for line in sample.split("Call graph:\n")[1].splitlines():
        if stack and (" Thread_" in line or line.startswith("Total number in stack")):
            break
        m = re.search(r"(\d+) (.+?)  \(in (.+?)\).*?\[0x([0-9a-f]+)[^]]*\]", line)
        if not m:
            continue
        n, name, image, addr = m.groups()
        # A collapsed frame can list multiple PCs. Use the representative PC.
        if table and image.lower() == "emacs":
            idx = bisect_right(keys, int(addr, 16) - slide) - 1
            if idx >= 0:
                name = table[keys[idx]].lstrip("_")
        while stack and stack[-1][0] >= m.start():
            stack.pop()
        if stack:
            counts[stack[-1][1]] -= int(n)
        stack.append((m.start(), name))
        counts[name] += int(n)
    if not counts or sum(counts.values()) <= 0:
        raise ValueError("no sample frames")
    return dict(samples=sum(counts.values()), top=dict(counts.most_common(12)))


def profile(exe, work):
    table = local_symbols(exe, work) if work else {}
    source = RUNTIME["SCRIPT"].read_text()
    before, rest = source.split("(defun lp-run (key function)")
    # Repeat only cases that can be reset by restoring point. Other
    # buffers are created once using the original workload setup.
    loop = """(defvar task (getenv "TASK"))
(defvar deadline (+ 3.3 (float-time)))
(defun lp-run (key function)
  (when (equal task key)
    (garbage-collect)
    (let ((pos (point)))
      (while (< (float-time) deadline)
        (goto-char pos)
        (funcall function))
      (kill-emacs 0))))
"""
    results = {}
    with tempfile.TemporaryDirectory() as home:
        script = Path(home) / "sample.el"
        script.write_text(before + loop + rest[rest.index("(defun lp-buffer-run "):])
        output = Path(home) / "sample.txt"
        for name in TASKS:
            env = RUNTIME["environment"](exe, home)
            with subprocess.Popen([exe, "-Q", "--batch", "-l", script], env=dict(env, TASK=name),
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as proc:
                subprocess.run(["/usr/bin/sample", str(proc.pid), "2", "1", "-file", output],
                               timeout=12, check=True)
                if proc.wait(timeout=12):
                    raise RuntimeError(name)
            results[name] = summarize(output.read_text(), table)
            output.unlink()
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("executable", type=Path)
    parser.add_argument("--work", type=Path, help="matching Lispect work directory for local symbols")
    args = parser.parse_args()
    print(json.dumps(profile(args.executable.resolve(strict=True), args.work), indent=2))
