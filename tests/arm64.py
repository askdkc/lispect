"""Darwin ARM64 integration tests. No external toolchain in the build PATH."""

import os
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HOST = Path(sys.argv[1]).resolve()
SOURCE = ROOT / "compiler/lispect.lisp"


def run(*args, stdin="", ok=True, solver=False):
    env = dict(os.environ, PATH=str(Path.cwd() / ("solver" if solver else "empty")))
    for key in ["LISPECT_RUNTIME_DIR", "LISPECT_ARM64_RUNTIME"]:
        env.pop(key, None)
    p = subprocess.run(
        args, env=env, input=stdin, text=True, capture_output=True, timeout=30
    )
    assert p.returncode == (0 if ok else 1), (args, p.returncode, p.stdout, p.stderr)
    if ok:
        assert not p.stderr, p.stderr
    return p.stdout if ok else p.stderr


def executable(path):
    data = Path(path).read_bytes()
    assert struct.unpack_from("<IIII", data)[:2] == (0xFEEDFACF, 0x0100000C)
    assert struct.unpack_from("<I", data, 12)[0] == 2  # MH_EXECUTE
    run("/usr/bin/codesign", "--verify", path)
    return data


def check():
    Path("solver").mkdir()
    z3 = shutil.which("z3")
    if z3:
        Path("solver/z3").symlink_to(z3)
    shutil.copyfile(SOURCE, "compiler.lisp")
    shutil.copy2(HOST, "compiler")
    run("./compiler", "build", "--arm64", "compiler.lisp", "-o", "stage 1")
    run("./stage 1", "build", "--arm64", "compiler.lisp", "-o", "stage 2")
    assert executable("stage 1") == executable("stage 2")
    assert (
        run("./stage 2", "emit-c", "compiler.lisp")
        == (ROOT / "bootstrap/seed.c").read_text()
    )
    changed = SOURCE.read_text().replace('"typechecked"', '"modified compiler"')
    assert changed != SOURCE.read_text()
    run("./stage 2", "build", "--arm64", "-", "-o", "changed", stdin=changed)
    assert executable("changed") != executable("stage 2")
    assert run("./changed", "check", "-", stdin="(print 42)") == "modified compiler\n"
    for example, expected in [
        ("closures", "42\n"),
        ("collector", "41\n42\n"),
        ("graphs", ""),
        ("macros", "once\n42\n"),
        ("while", "42\n"),
        ("fold", "3628800\n"),
        ("lists", "(2 3 5 7 11)\n(11 7 5 3 2)\n"),
        ("compiler-io", "return result;\n"),
    ]:
        src = ROOT / "examples" / (example + ".lisp")
        assert run("./stage 2", "run", "--arm64", src) == expected
    if z3:
        for name, expected in [("higher-order", "42\n"), ("invariant", "1000000\n")]:
            src = ROOT / "examples" / (name + ".lisp")
            assert (
                run("./stage 2", "run", "--arm64", "--verified", src, solver=True)
                == expected
            )
    probe = """
    (defun id ((x i64)) i64 x)
    (defun mix ((x i64) (n i64)) i64
      (logxor (logior (shr x n) (shl x 3)) (logand x 65535)))
    (defun apply ((g (fn (i64) i64))) i64 (funcall g -9223372036854775808))
    (defun fact ((x i64)) i64 (if (< x 2) 1 (* x (fact (- x 1)))))
    (assert (= (apply (function id)) -9223372036854775808))
    (assert (= (+ 9223372036854775807 1) -9223372036854775808))
    (assert (= (/ -9223372036854775808 -1) -9223372036854775808))
    (assert (= (rem -9 4) -1))
    (assert (= (fact 10) 3628800))
    (assert (or true (= (/ 1 0) 0)))
    (assert (not (and false (= (/ 1 0) 0))))
    (assert (= (fold (i -5 5) (total 1) (+ total i)) -4))
    (assert (= (fold (i 10 2) (total 77) (+ total i)) 77))
    (unless false (print (arg 0)))
    (when true (print "日本語"))
    (print (mix (arg-int 1) (arg-int 2)))
    """
    run("./stage 2", "build", "--arm64", "-", "-o", "sample", stdin=probe)
    for x, n in [(-1, 1), (23, -1), (2**63 - 1, 64), (-(2**63), 65), (2**48, 17)]:
        value = ((x >> (n & 63)) | (x << 3)) ^ (x & 65535)
        value = (value + 2**63) % 2**64 - 2**63
        assert (
            run("./sample", "--arm64", str(x), str(n)) == f"--arm64\n日本語\n{value}\n"
        )
    # Exercise non-immediate offsets in loads, stores, argument setup and clears.
    big = "(print (+ " + " ".join(["1"] * 1500) + "))"
    assert run("./stage 2", "run", "--arm64", "-", stdin=big) == "1500\n"
    assert "requires failed" in run(
        "./stage 2",
        "run",
        "--arm64",
        "-",
        stdin="(defun f ((x i64)) i64 (requires (> x 0)) x) (f 0)",
        ok=False,
    )
    assert "ensures failed" in run(
        "./stage 2",
        "run",
        "--arm64",
        "-",
        stdin="(defun f () i64 (ensures (= result 2)) 1) (f)",
        ok=False,
    )
    prior = executable("sample")
    for flag, source in [
        ([], "(print (+ 1 true))"),
        (["--jobs", "2"], "(print 42)"),
        (["--shared"], "(defun f () i64 42)"),
        (["--verified"], "(defthm false-claim () false)"),
    ]:
        run(
            "./stage 2",
            "build",
            "--arm64",
            *flag,
            "-",
            "-o",
            "sample",
            stdin=source,
            ok=False,
            solver=bool(z3),
        )
        assert Path("sample").read_bytes() == prior
    assert "overwrite" in run(
        "./stage 2",
        "build",
        "--arm64",
        "compiler.lisp",
        "-o",
        "compiler.lisp",
        ok=False,
    )
    print(
        "ARM64 self-host, modified compiler, code signatures and execution checks passed"
    )


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        os.chdir(directory)
        check()
