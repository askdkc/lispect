"""Exercise remaining-site selection and compiler calls without starting Emacs."""
from contextlib import nullcontext
from hashlib import sha256
from pathlib import Path
import runpy
from types import SimpleNamespace
from unittest.mock import patch

root = Path(__file__).resolve().parents[1]
driver = runpy.run_path(str(root / "tools/emacs-remaining.py"))
kit = driver["KIT"]
build = Path("/virtual/work/compiled/build")
scratch = build / "remaining"
saved = {}
inputs = {build / "definitions.tsv": "library\tdone.el\tready\n"}
calls = []


def execute(cmd, **kwargs):
    calls.append(cmd)
    if cmd[0] == build / "core/bootstrap-emacs":
        assert cmd[-1] == scratch / "lisp/pending.el"
        assert build / "runtime/library-capture.el" in cmd
        return SimpleNamespace(returncode=0)
    assert cmd[1] == "check-library"
    assert saved[scratch / "lisp/pending.el.inline"] == "(defun helper () t)\n"
    return SimpleNamespace(returncode=0, stdout="checked\t1", stderr="")


def captured(folder, **kwargs):
    if folder == build:
        return {"known.el": [(0, 0, "", "known")], "tools/shared.el": [(0, 0, "", "helper")]}
    return {"pending.el": [(0, 0, "", "candidate")]}


with patch.object(Path, "read_text", lambda p: inputs[p]), \
     patch.object(Path, "write_text", lambda p, data: saved.update({p: data})), \
     patch.object(Path, "read_bytes", lambda p: b"(eval-when-compile (require 'shared))\n" if p.suffix == ".el" else b""), \
     patch.object(Path, "mkdir"), patch.object(Path, "glob", return_value=[]), \
     patch.object(Path, "is_dir", lambda p: p == build / "runtime"), \
     patch("shutil.copy2") as copy, patch("subprocess.run", execute), \
     patch("tempfile.TemporaryDirectory", return_value=nullcontext(scratch)) as staging, \
     patch.dict(kit["PLAN"], save=lambda p, data: saved.update({p: data})), \
     patch.dict(kit, capture_sites=captured, verified_site=lambda *_: "(defun candidate () (helper))"), \
     patch.dict(kit, inline_lookup=lambda build: lambda *_: "(defun helper () t)"):
    driver["remaining"](build, 1)
    staging.assert_not_called()
    assert not calls and saved[build / "remaining.tsv"] == ""
    inputs[build / "preloaded.txt"] = "subr.el\n"
    inputs[build / "definitions.tsv"] += "macro\tknown.el\tknown\nbytecode\tpending.el\tcandidate\n"
    driver["remaining"](build, 1)
    copy.assert_called_once_with(build / "lisp/pending.el", scratch / "lisp/pending.el")
    assert len(calls) == 2
    assert saved[build / "remaining.tsv"] == (
        "known.el\tknown\tunselected\tpreviously captured\n"
        "pending.el\tcandidate\tcandidate\tcheck-library\n")
print("Empty scan, known-site exclusion, projected hook and compile-time inline provider passed")

# Two callers share a provider, but each captured span must still be verified.
source = build / "lisp/shared.el"
compiled = source.with_suffix(".elc")
payload = b"\n(defalias 'helper #[0 ...])"
files = {source: b"(defsubst helper () t)\n(defsubst plain () t)\n",
         compiled: payload + b"\n[function-put helper x put byte-optimizer byte-compile-inline-expand]"}
record = (0, len(payload), sha256(payload).hexdigest(), "helper", "()", "(defun helper () t)")
providers = kit["inline_providers"]({"shared.el": [record]})
reads = []


def read_provider(path):
    reads.append(path)
    return files[path]


with patch.object(Path, "read_bytes", read_provider):
    lookup = kit["inline_lookup"](build)
    assert lookup("shared.el", (0, 0, "", "missing")) is None
    assert reads == [source]
    assert lookup("shared.el", (0, 0, "", "plain")) is None
    for caller in ["a.el", "b.el"]:
        assert kit["library_inlines"](lookup, providers, caller, ["(helper)"], b"", {b"shared"}) == [record[-1]]
    assert not kit["library_inlines"](lookup, providers, "c.el", ["(helper)"], b"helper", {b"shared"})
    try:
        lookup("shared.el", (*record[:2], "bad", *record[3:]))
    except ValueError as exc:
        assert "definition mismatch" in str(exc)
    else:
        raise AssertionError("cached bytecode bypassed span verification")
    assert reads == [source, compiled]
    files[source] = b"(defsubst helper-extra () t)"
    assert kit["inline_lookup"](build)("shared.el", record) is None
    assert reads == [source, compiled, source]
print("Inline indexes shared only within one pass, per-site hash and runtime lookup preserved")
