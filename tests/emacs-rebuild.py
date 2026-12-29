"""Check the native compilation barrier and selective retry with real tools."""
import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
from unittest.mock import patch

root = Path(__file__).resolve().parent.parent
compiler = Path(sys.argv[1]).resolve()
driver = runpy.run_path(str(root / "tools/emacs-rebuild.py"))


def unit(n):
    return f'''(linkage "define i64 @answer() {{
")
(native ("@answer") i64 0 ()
  (block "0" ()
    (return "{n}")))
(linkage "}}
")
'''


with tempfile.TemporaryDirectory() as tmp:
    source = Path(tmp).resolve() / "inputs"
    source.mkdir()
    out = Path(tmp) / "native"
    names = ["first", "second", "third"]
    (source / "objects.txt").write_text("".join(f"{name}.o\n" for name in names))
    first, second, third = [source / f"{name}.lisp" for name in names]
    first.write_text(unit(1))
    second.write_text("(bad)")
    third.write_text("(wrong)")

    def attempt(errors=()):
        result = subprocess.run([sys.executable, root / "tools/emacs-rebuild.py", compiler,
                                 source, out, "3"], capture_output=True, text=True)
        assert bool(result.returncode) == bool(errors), result
        diagnostics = json.loads((out / "native-errors.json").read_text())
        assert set(diagnostics) == set(errors), (diagnostics, result)
        return result.stdout

    attempt(["second.o", "third.o"])
    assert not list(out.glob("*.o"))
    first_ir = out / "first.native.ll"
    stamp = first_ir.stat().st_mtime_ns
    second.write_text(unit(2))
    # A malformed ABI envelope reaches clang only after the Lispect checks.
    third.write_text(unit(3).replace("define i64", "not_valid i64"))
    assert "1 reused" in attempt(["third.o"])
    assert first_ir.stat().st_mtime_ns == stamp
    assert not (out / "third.o").exists() and not list(out.glob("*.tmp"))
    original = (out / "first.o").stat().st_mtime_ns
    third.write_text(unit(3))
    assert attempt().count("2 reused") == 2
    assert attempt().count("3 reused") == 2
    second.write_text(unit(42))
    assert attempt().count("2 reused") == 2
    assert "ret i64 42" in (out / "second.native.ll").read_text()
    (out / "third.o").write_bytes(b"damaged")
    first_ir.write_text("damaged")
    assert attempt().count("2 reused") == 2
    assert (out / "third.o").stat().st_size > 7 and "ret i64 1" in first_ir.read_text()
    assert (out / "first.o").stat().st_mtime_ns == original
    first.write_text(unit(8))
    real_run = subprocess.run

    def edit_while_compiling(cmd, **kwargs):
        result = real_run(cmd, **kwargs)
        if cmd[-1] == "first.o.tmp":
            first.write_text(unit(9))
        return result

    with patch.object(subprocess, "run", side_effect=edit_while_compiling):
        try:
            driver["rebuild"](compiler, source, out, 2)
        except ValueError as exc:
            assert "native verify failed" in str(exc)
        else:
            raise AssertionError("concurrent edit did not invalidate the build")
    assert attempt().count("2 reused") == 2
    assert "ret i64 9" in first_ir.read_text()
    with driver["prepare"](out, source):
        result = subprocess.run([sys.executable, root / "tools/emacs-rebuild.py", compiler,
                                 source, out], capture_output=True)
        assert result.returncode
    (out / "native.pending").rename(out / "native.complete")
    try:
        driver["rebuild"](compiler, source, out, 1)
    except ValueError:
        pass
    else:
        raise AssertionError("published build was writable")
print("Native preflight, backend retry, content validation and publication lock passed")
