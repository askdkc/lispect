"""Compare the same lispect-cl on freshly configured SBCL make-host-1 runs."""
import argparse
import hashlib
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile
import time

REV = "deb779f4c2a8997a4d7aae4882e95cb90a718215"


def configure(source, tree, host):
    subprocess.run(["git", "-c", "advice.detachedHead=false", "clone", "-q",
                    "--no-local", source, tree], check=True)
    if subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=tree).decode().strip() != REV:
        raise ValueError("unexpected SBCL revision")
    with (tree.parent / (tree.name + ".config")).open("wb") as log:
        subprocess.run(["sh", "make-config.sh", "--xc-host=" + host, "--check-host-lisp"],
                       cwd=tree, stdout=log, stderr=subprocess.STDOUT, check=True)


def stage(tree):
    log = tree.parent / (tree.name + ".log")
    with log.open("wb") as out:
        start = time.monotonic()
        result = subprocess.run(["sh", "make-host-1.sh"], cwd=tree,
                                stdout=out, stderr=subprocess.STDOUT)
        elapsed = time.monotonic() - start
    return result.returncode, elapsed, log.read_text(errors="replace").replace(str(tree), ".")


def checkpoint(tree, rc, log):
    files = {str(p.relative_to(tree)): hashlib.sha256(p.read_bytes()).hexdigest()
             for p in (tree / "obj/from-host").rglob("*.lpc")}
    diagnostics = [line for line in log.splitlines()
                   if line.startswith(("COMPILE ", "FASL ", "Warning:", "component ",
                                       "byte ", "--stdin@"))]
    if not files or (rc and not any(line.startswith("--stdin@") for line in diagnostics)):
        raise SystemExit("no comparable compilation checkpoint")
    return rc, files, diagnostics


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, default=Path("target/sbcl-port/sbcl"))
    parser.add_argument("--image", type=Path, default=Path("target/arm64/lispect-cl"))
    parser.add_argument("--lispect", type=Path, default=Path("target/arm64/lispect"))
    parser.add_argument("--pairs", type=int, default=3)
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error("need at least one pair")
    work = Path(tempfile.mkdtemp(dir=args.source.resolve().parent, prefix="host-ab."))
    print(work, flush=True)
    ref = work / "reference"
    configure(args.source, ref, "sbcl --noinform --no-sysinit --no-userinit --disable-debugger")
    if stage(ref)[0]:
        raise SystemExit("SBCL reference failed")
    ucd = list((ref / "output/ucd").iterdir())
    if len(ucd) != 36:
        raise SystemExit("incomplete Unicode reference")
    samples = {"control": [], "enabled": []}
    baseline = None
    for i in range(args.pairs):
        for mode in (samples if i % 2 == 0 else reversed(samples)):
            tree = work / f"{mode}-{i}"
            host = f"{args.image.resolve()} --sbcl-source-host --stdin --trace"
            if mode == "control":
                host += " --no-host-reductions"
            configure(args.source, tree, host + f" --build-root={tree} --step-limit=1000000000")
            reader = tree / "src/cold/shebang.lisp"
            reader.write_bytes(subprocess.check_output(
                [args.lispect, "run", "compiler/sbcl/cold-reader-port.lisp", reader]))
            # Upstream OUTPUTS-UP-TO-DATE compares whole seconds strictly.
            time.sleep(1.1)
            (tree / "output/ucd").mkdir(exist_ok=True)
            for path in ucd:
                shutil.copyfile(path, tree / "output/ucd" / path.name)
            rc, seconds, log = stage(tree)
            if "Building Unicode data" in log:
                raise SystemExit("Unicode reference was not reused")
            result = checkpoint(tree, rc, log)
            files = result[1]
            print(mode, i, f"{seconds:.3f}s", "exit", rc, len(files), "FASLs", flush=True)
            for line in log.splitlines():
                if line.startswith(("host tally", "native components")) or line.endswith(" exit"):
                    print(line, flush=True)
            if baseline is None:
                baseline = result
            elif baseline != result:
                raise SystemExit("different artifacts, exit status, compilation order or diagnostics")
            samples[mode].append(seconds)
    print("Matching FASLs. Median seconds", {m: statistics.median(v) for m, v in samples.items()})
    if baseline[0]:
        last = next((s for s in reversed(baseline[2]) if s.startswith("COMPILE ")), "")
        raise SystemExit(f"Both hosts stopped during {last}\n{baseline[2][-1]}")


if __name__ == "__main__":
    main()
