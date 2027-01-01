"""Batch drivers for the compiler's integer entry points, without per-row builds."""
import hashlib
import json
from pathlib import Path
import platform
import subprocess

ROOT = Path(__file__).resolve().parents[1]
DARWIN_ARM = platform.system() == "Darwin" and platform.machine() == "arm64"


def run(*argv, source="", error=None, env=None, timeout=90):
    p = subprocess.run(argv, text=True, input=source, capture_output=True,
                       timeout=timeout, env=env)
    if error is not None:
        assert p.returncode and error in p.stderr, (argv, p.returncode, p.stderr[:500])
    else:
        assert not p.returncode, (argv[:12], p.returncode, p.stderr[:500])
    return p.stdout


def script(source, name, arity):
    """Keep the definition identical. Only the trailing caller changes."""
    definition, call = source.rsplit("\n(print ", 1)
    assert call.startswith("(" + name + " ")
    args = " ".join(f"(arg-int (+ (* row {arity}) {k}))" for k in range(arity))
    return definition + f"""
(fold (row 0 (/ (argc) {arity})) (last 0)
  (print ({name} {args})) last)
"""


def compare(binary, inputs, answers):
    assert len(inputs) == len(answers) > 0
    # Bounded argument size, including on systems with small ARG_MAX.
    for start in range(0, len(inputs), 256):
        rows = inputs[start:start+256]
        out = run(binary, *(str(x) for row in rows for x in row))
        got = list(map(int, out.splitlines()))
        assert len(got) == len(rows), (binary, start, len(got))
        for j, observed in enumerate(got):
            expected = answers[start+j]
            assert observed == expected, (binary, start+j, rows[j], expected, observed)


def build(lp, directory, tag, flags, source):
    log = directory / (tag + ".json")
    binary = directory / tag
    run(lp, "build", *flags, "--opt-report", log, "-", "-o", binary, source=source)
    report = json.loads(log.read_text())
    assert report["schema"] == 1 and report["regions"]
    return binary, report["regions"]


def digest(data):
    return hashlib.sha256(json.dumps(data, separators=(",", ":")).encode()).hexdigest()
