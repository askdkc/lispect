"""Exercise preload site selection on Emacs 31 subr.elc in memory."""
from hashlib import sha256
from io import StringIO
from pathlib import Path
import runpy
import sys
from unittest.mock import patch

root = Path(__file__).resolve().parents[1]
kit = runpy.run_path(str(root / "tools/emacs-kit.py"))
raw = (Path(sys.argv[1]) / "subr.elc").read_bytes()
records, rows = [], []
for name in ("ignore", "always", "cadr", "when", "unless", "push"):
    # These six known forms each occupy one line of the pinned build.
    # Production offsets come from byte-compile-output-file-form.
    start = raw.index(f"\n(defalias '{name} ".encode())
    # The next definition's lazy documentation can begin on this line.
    body = raw[start:raw.index(b"\n", start+1)].split(b"#@", 1)[0]
    macro = name in ("when", "unless", "push")
    assert body.endswith(b"]))" if macro else b"])")
    signature = "((0 . many) nil nil" + (" macro)" if macro else ")")
    rows.append(f'({name} "subr.el" {signature})\n')
    records.append((start, len(body), sha256(body).hexdigest(), name, signature, "nil"))

with patch.object(Path, "read_text", return_value="".join(rows)):
    # The last binding is the only one eligible for the saved slot.
    earlier = (1, *records[0][1:])
    sites = kit["preload_ranges"](root, {"subr.el": [*records, earlier]})["subr.el"]
    assert len(sites) == len(rows) and 1 not in sites
    try:
        kit["preload_ranges"](root, {"subr.el": [*records, records[0]]})
    except ValueError:
        pass
    else:
        raise AssertionError("duplicate position accepted")

patched = bytearray(raw)
for index, row in enumerate(records):
    start, size, _, name, _, _ = row
    record, slot = sites[start]
    assert slot[0] == index
    stub = kit["preload_stub"](raw, "subr.el", record, slot)
    assert stub == f"\n(defalias '{name} (lispect--p {index}))".encode()
    patched[start:start+size] = stub.ljust(size)
    for invalid, binding in [(raw, (index, not slot[1])), (patched, slot)]:
        try:
            kit["preload_stub"](invalid, "subr.el", record, binding)
        except ValueError:
            pass
        else:
            raise AssertionError("stale or mismatched preload accepted")
assert len(patched) == len(raw)
assert patched.count(b"(lispect--p ") == 6

# The fourth defalias argument overrides the bytecode's embedded doc.
documented = b"\n(defalias 'setter #[771 \"abc\" [] 8 (#$ . 7398)] '(#$ . 7568))"
record = (0, len(documented), sha256(documented).hexdigest(), "setter", "((3 . 3) nil nil)", "nil")
assert kit["preload_stub"](documented, "byte-run.el", record, (12, False)) == (
    b"\n(defalias 'setter (lispect--p 12) '(#$ . 7568))")

class Hook(StringIO):
    def __exit__(self, *args):
        pass

hook = Hook()
with patch.object(Path, "open", return_value=hook):
    kit["write_site_load"](root, "preloaded", ["a.eln", "b.eln"])
source = hook.getvalue()
assert source.index("b.eln") < source.index("lispect--preload-bindings")
assert source.count("(") == source.count(")")
print("Preload reload slots, byte offsets, macros, duplicate definitions and stale input rejection passed")

# Exercise the complete packaging path, including a transient earlier
# definition and an initializer in the same file. No Emacs or disk output.
b = Path("/virtual/build")
aliases = [*records, records[0], records[2]]
def copy_case(providers, data):
    calls = []
    def read(path):
        assert path == b / "lisp/subr.elc"
        calls.append(path)
        return data
    manifest = "".join(
        f"consumer.el\t{sym}\t{i}\t1\tstub\t{sig}\t@copy {digest} subr.el\n"
        for i, (_, _, digest, sym, sig, _) in enumerate(aliases))
    with patch.object(Path, "glob", return_value=[b / "sites/a.tsv"]), \
         patch.object(Path, "read_text", return_value=manifest), patch.object(Path, "read_bytes", read):
        result = kit["capture_sites"](b, providers={"subr.el": providers}, provider_tree=b / "lisp")
    assert len(calls) == 1
    assert [row[3] for row in result["consumer.el"]] == [r[3] for r in aliases]
    assert [row[0] for row in result["consumer.el"]] == list(range(len(aliases)))

providers = [(*r[:-1], f"({'defmacro' if r[4].endswith(' macro)') else 'defun'} {r[3]} () nil)")
             for r in records]
copy_case(providers, raw)
for candidates, data in ((providers[1:], raw), (providers + providers, raw), (providers, raw[1:])):
    try:
        copy_case(candidates, data)
    except ValueError:
        pass
    else:
        raise AssertionError("accepted missing, ambiguous or stale copy provider")
print(f"{len(aliases)} copied sites used one {len(raw)}-byte provider read in manifest order")

prefix = raw[records[0][0]:records[0][0]+records[0][1]]
first = (0, len(prefix), sha256(prefix).hexdigest(), "ignore", records[0][4], "(defun ignore () nil)")
late = [(r[0] + len(prefix), *r[1:]) for r in records]
initializer = b"\n(provide 'lispect-preload-example)"
library = prefix + raw + initializer
input_files = {
    b / "preloaded.txt": b"subr.el\n",
    b / "selected.sexp": "".join(rows).encode(),
    b / "lisp/subr.elc": library,
    b / "lisp/subr.el": b"",
    b / "sites/0000.tsv": "".join(
        f"subr.el\t{sym}\t{offset}\t{length}\t{digest}\t{sig}\t{form}\n"
        for offset, length, digest, sym, sig, form in [first, *late]).encode(),
    b / "sites/0000.tsv.init": (
        f"subr.el\t{len(prefix)+len(raw)}\t{len(initializer)}\t{sha256(initializer).hexdigest()}\n"
    ).encode(),
}
outputs = {}
reads = []


def save(path, data):
    assert path not in input_files and path not in outputs
    outputs[path] = data.encode() if isinstance(data, str) else bytes(data)


def bootstrap(*args, **kw):
    assert args[-1] == "--bootstrap-scan"
    input_files[b / "unconverted.tsv"] = b"bytecode\tsubr.el\tignore\n" + "".join(
        f"preloaded{'-macro' if r[4].endswith(' macro)') else ''}\tsubr.el\t{r[3]}\n" for r in late
    ).encode()


def package():
    with patch.object(Path, "glob", lambda path, pat: [p for p in input_files if p.parent == path and p.match(pat)]), \
         patch.object(Path, "read_bytes", lambda path: reads.append(path) or input_files[path]), \
         patch.object(Path, "read_text", lambda path: input_files[path].decode()), \
         patch.object(Path, "is_dir", lambda path: path == b / "lispect-elisp"), \
         patch.object(Path, "mkdir"), patch.object(Path, "write_text", save), patch.object(Path, "write_bytes", save), \
         patch.dict(kit["prepare_libraries"].__globals__, run=bootstrap), \
         patch.dict(kit["REBUILD"], save=save), patch.dict(kit["PLAN"], save=save):
        ranges = {}
        captured = kit["capture_sites"](b, ranges=ranges)
        assert captured["subr.el"] == [first]
        kit["prepare_libraries"](b, b / "staged", captured, 1, ranges)


package()
assert reads.count(b / "lisp/subr.elc") == 1
result = outputs[b / "library-patches/subr.elc"]
assert len(result) == len(library)
assert result.startswith(b"\n(defalias 'ignore (lispect--fn 0 0))")
assert result[len(prefix):-len(initializer)] == patched
assert result[-len(initializer):].rstrip() == b"\n(lispect--i 1 0)"
assert len(outputs[b / "reloads.tsv"].splitlines()) == 6
assert len(outputs[b / "libraries.tsv"].splitlines()) == 1
assert input_files[b / "lisp/subr.elc"] == library
print("Combined native reload, earlier definition and initializer packaging passed")

# An initializer-only file sorts before two libraries spanning three units.
# The first initializer still belongs to unit 3, including at slot rollover.
outputs.clear()
reads.clear()
input_files[b / "lisp/z.el"] = b""
input_files[b / "lisp/z.elc"] = prefix * 101
input_files[b / "sites/0000.tsv"] += "".join(
    f"z.el\tignore\t{i * len(prefix)}\t{len(prefix)}\t{first[2]}\t{first[4]}\t{first[5]}\n"
    for i in range(101)).encode()
input_files[b / "lisp/a.elc"] = initializer * 100
input_files[b / "sites/0000.tsv.init"] += "".join(
    f"a.el\t{i * len(initializer)}\t{len(initializer)}\t{sha256(initializer).hexdigest()}\n"
    for i in range(100)).encode()
package()
assert all(reads.count(b / "lisp" / name) == 1 for name in ("a.elc", "z.elc", "subr.elc"))
assert outputs[b / "library-patches/a.elc"].startswith(b"\n(lispect--i 3 0)")
assert outputs[b / "library-patches/subr.elc"][-len(initializer):].rstrip() == b"\n(lispect--i 4 0)"
assert outputs[b / "libraries/lib-2.el"].count(b"(defun ignore ") == 1
assert outputs[b / "libraries/lib-3.el"].count(b"(defun lispect--init-") == 100
print("Single-read patching across function and initializer unit boundaries passed")
