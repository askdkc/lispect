"""Compare unchanged Lisp kernels on SBCL, Emacs and both Lispect frontends."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import pty
import shutil
from statistics import median
import subprocess
import tempfile
import time

HERE = Path(__file__).resolve().parent
KERNELS = (HERE / "kernels.lisp").read_text()
TYPED = (HERE / "typed.lisp").read_text()
# Extra batch repetitions amortize the timing boundary on the faster runtimes.
# Only the driver changes, never a kernel or its arguments.
CASES = {
    "squares": (50000, sum(i*i for i in range(50000)), 200, 30),
    "fib": (22, 17711, 250, 30),
    "lists": (5000, sum(range(1, 5001)), 1000, 100),
}
ENGINES = ["SBCL", "Emacs", "Lispect-CL", "Lispect-EL", "Lispect-typed"]
TYPED_REPEATS = {"squares": 2000, "fib": 50000, "lists": 25}
SBCL = ["sbcl", "--noinform", "--no-sysinit", "--no-userinit", "--non-interactive"]
EMACS = ["emacs", "-Q", "--batch", "--eval",
         "(setq native-comp-jit-compilation nil native-comp-speed 2)"]


def run(cmd, cwd):
    start = time.perf_counter_ns()
    p = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=120)
    ms = (time.perf_counter_ns() - start) / 1e6
    if p.returncode:
        raise RuntimeError(f"{cmd}: {p.stderr}\n{p.stdout}")
    return p.stdout, ms


def extension(engine):
    if engine == "Lispect-typed":
        return "lisp"
    return "cl" if engine in ("SBCL", "Lispect-CL") else "el"


def commands(engine, compiler):
    if engine == "SBCL":
        build = SBCL + ["--eval", '(compile-file "test.cl" :output-file "test.fasl")']
        return build, SBCL + ["--load", "test.fasl"], "test.fasl"
    if engine == "Emacs":
        build = EMACS + ["--eval", """(progn (require 'comp)
          (unless (native-comp-available-p) (error "Native compiler unavailable"))
          (native-compile (expand-file-name "test.el") (expand-file-name "test.eln")))"""]
        return build, EMACS + ["--load", "./test.eln"], "test.eln"
    suffix = extension(engine)
    exe = "test-" + suffix
    return [compiler, "build", "--arm64", "test." + suffix, "-o", exe], ["./" + exe], exe


def build(engine, compiler, cwd, source):
    build_cmd, execute, output = commands(engine, compiler)
    ext = extension(engine)
    (cwd / ("test." + ext)).write_text(source)
    artifact = cwd / output
    artifact.unlink(missing_ok=True)
    _, elapsed = run(build_cmd, cwd)
    if not artifact.is_file():
        raise RuntimeError(f"Missing {artifact}")
    return elapsed, execute


def check_native(engine, cmd, cwd):
    if engine == "Emacs":
        assertion = """(dolist (f '(lp-squares lp-fib lp-lists))
          (unless (native-comp-function-p (symbol-function f))
            (error "Not native: %s" f)))"""
    elif engine == "SBCL":
        assertion = """(dolist (f '(lp-squares lp-fib lp-lists))
          (assert (compiled-function-p (symbol-function f))))"""
    else:
        desc, _ = run(["file", cmd[0]], cwd)
        if "Mach-O" not in desc or "arm64" not in desc:
            raise RuntimeError(desc)
        return
    run(cmd + ["--eval", assertion], cwd)


def checked(output, expected):
    if output.split() != [str(x) for x in expected]:
        raise RuntimeError(f"Unexpected results {output!r}, expected {expected}")


def batches(cmd, cwd, answers, runs):
    # A tty keeps stdout line buffered. Discard the first complete pass, then
    # measure between consecutive checksum lines in the same process.
    master, slave = pty.openpty()
    with os.fdopen(master, "rb", buffering=0) as stream, tempfile.TemporaryFile() as err:
        with subprocess.Popen(cmd, cwd=cwd, stdout=slave, stderr=err) as p:
            os.close(slave)
            last = None
            readings = {case: [] for case in answers}
            try:
                for i in range(runs + 1):
                    for case, (expected, repeats) in answers.items():
                        line = stream.readline()
                        now = time.perf_counter_ns()
                        checked(line.decode(), [expected * repeats])
                        if i:
                            ms = (now - last) / 1e6
                            if ms < 2:
                                raise RuntimeError(f"Batch too short or stdout buffered: {case} {ms} ms")
                            readings[case].append(ms / repeats)
                        last = now
                if p.wait(timeout=10):
                    raise RuntimeError("Execution failed")
            except Exception:
                p.kill()
                err.seek(0)
                print(err.read().decode())
                raise
    return readings


def steady(engine, compiler, cwd, runs):
    body = []
    answers = {}
    for case, (n, value, sb, em) in CASES.items():
        count = {"SBCL": sb, "Emacs": em, "Lispect-typed": TYPED_REPEATS[case]}.get(engine, {"squares": 2000, "fib": 50000, "lists": 20000}[case])
        if engine == "Lispect-typed":
            body.append(f"(print (fold (j 0 {count}) (acc 0) (+ acc (lp-{case} {n}))))")
        else:
            body.append(f"""(let ((acc 0))
          (dotimes (j {count}) (setq acc (+ acc (lp-{case} {n}))))
          (princ acc) (terpri))""")
        answers[case] = (value, count)
    if engine == "Lispect-typed":
        source = TYPED + f"\n(fold (batch 0 {runs+1}) (ignored 0)\n" + "\n".join(body) + " 0)\n"
    else:
        source = KERNELS + f"\n(dotimes (batch {runs+1})\n" + "\n".join(body) + ")\n"
    _, execute = build(engine, compiler, cwd, source)
    if engine in ("SBCL", "Emacs"):
        check_native(engine, execute, cwd)
    return batches(execute, cwd, answers, runs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compiler", type=Path, default=HERE.parents[1] / "target/arm64/lispect")
    parser.add_argument("--runs", type=int, default=9)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("At least one run is required")
    compiler = args.compiler.resolve()
    source = KERNELS + "".join(f"\n(princ (lp-{k} {v[0]})) (terpri)\n" for k, v in CASES.items())
    typed = TYPED + "".join(f"\n(print (lp-{k} {v[0]}))\n" for k, v in CASES.items())
    expected = [v[1] for v in CASES.values()]
    results = {e: {"compile": [], "first_run": [], "relaunch": []} for e in ENGINES}
    with tempfile.TemporaryDirectory() as temp:
        base = Path(temp)
        emacs = run(EMACS + ["--eval", "(princ emacs-version)"], base)[0]
        hardware = json.loads(run(["system_profiler", "SPHardwareDataType", "-json"], base)[0])
        info = dict(os=platform.mac_ver()[0], arch=platform.machine(),
                    cpu=hardware["SPHardwareDataType"][0].get("chip_type"),
                    sbcl=run(["sbcl", "--version"], base)[0].strip(), emacs=emacs,
                    gcc=run(["gcc-16", "-dumpfullversion"], base)[0].strip() if shutil.which("gcc-16") else None,
                    lispect=run([compiler, "--version"], base)[0].strip(),
                    lispect_sha256=hashlib.sha256(compiler.read_bytes()).hexdigest(),
                    source_sha256=hashlib.sha256(source.encode()).hexdigest())
        print(info, flush=True)
        dirs = {e: base / e for e in ENGINES}
        for cwd in dirs.values():
            cwd.mkdir()
        for i in range(args.runs + 1):
            offset = i % len(ENGINES)
            for engine in ENGINES[offset:] + ENGINES[:offset]:
                cwd = dirs[engine]
                elapsed, execute = build(engine, compiler, cwd, typed if engine == "Lispect-typed" else source)
                if not i:
                    check_native(engine, execute, cwd)
                out, ms = run(execute, cwd)
                checked(out, expected)
                # Newly produced executables may have a large one-time
                # launch cost on macOS. Time a second fresh process too.
                out, again = run(execute, cwd)
                checked(out, expected)
                if i:
                    results[engine]["compile"].append(elapsed)
                    results[engine]["first_run"].append(ms)
                    results[engine]["relaunch"].append(again)
            print(f"Validated suite {i}/{args.runs}", flush=True)
        for engine in ENGINES:
            results[engine].update(steady(engine, compiler, dirs[engine], args.runs))
            print(engine, {k: round(median(v), 6) for k, v in results[engine].items()}, flush=True)
    if args.out:
        args.out.write_text(json.dumps(dict(environment=info, cases=CASES, typed_repeats=TYPED_REPEATS, samples_ms=results),
                                       indent=2) + "\n")


if __name__ == "__main__":
    main()
