"""Time clean Apple silicon builds from the same trusted Emacs archive."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import runpy
from statistics import median
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
SAMPLE = runpy.run_path(str(Path(__file__).with_name("compare-builds.py")))["sample"]
SOURCE = "emacs-emacs-31.1.90"
ARCHIVE = "996bde3a78ccac2e78225f1a4d69d2990411f7a4312e6722cdd1fc6ecb3226fa"
CONFIG = ["--with-ns", "--enable-ns-self-contained", "--with-native-compilation=yes",
          "--with-tree-sitter", "--with-gnutls", "--without-mailutils", "--without-dbus"]


def measure(work, label, cwd, env, command):
    with (work / (label + ".log")).open("xb") as log:
        subprocess.run(["/usr/bin/time", "-lp", "-o", work / (label + ".time"), *command],
                       cwd=cwd, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)


def sample_program(exe, rounds):
    version = subprocess.check_output([exe, "--version"], text=True).splitlines()[0]
    if version != "GNU Emacs 31.1.90":
        raise ValueError(version)
    with tempfile.TemporaryDirectory() as home:
        SAMPLE(exe, home)
        rows = [SAMPLE(exe, home) for _ in range(rounds)]
    return {"executable_bytes": exe.stat().st_size,
            "executable_sha256": sha256(exe.read_bytes()).hexdigest(),
            "median_ms": {key: median(r[key] for r in rows) for key in rows[0]},
            "samples": rows}


def build(archive, work, rounds):
    # Discard each private checkout, cache and app before extracting
    # the next. Only timing files, logs and small reports survive.
    work.mkdir(parents=True)
    for name in ("make", "lispect"):
        with tempfile.TemporaryDirectory(dir=work) as tmp:
            dest = Path(tmp)
            home = dest / "home"
            home.mkdir()
            subprocess.run(["tar", "-xzf", archive, "-C", dest], check=True)
            env = dict(os.environ, HOME=str(home))
            for key in ("MAKEFLAGS", "MFLAGS", "NATIVE_FULL_AOT", "LISPECT_PREBUILT"):
                env.pop(key, None)
            cwd = dest / SOURCE
            if name == "make":
                env.update(PATH="/opt/homebrew/opt/texinfo/bin:/opt/homebrew/bin:" + env["PATH"],
                           SDKROOT=subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip(),
                           CPPFLAGS="-I/opt/homebrew/include",
                           LDFLAGS="-L/opt/homebrew/lib -L/opt/homebrew/lib/gcc/current")
                measure(work, "autogen", cwd, env, ["./autogen.sh"])
                measure(work, "configure", cwd, env,
                        ["./configure", *CONFIG, "--prefix=" + str(dest / "prefix"), "CFLAGS=-O2"])
                measure(work, "make", cwd, env, ["make"])
                exe = cwd / "src/emacs"
            else:
                env["PATH"] = str(ROOT / "target/arm64") + ":" + env["PATH"]
                measure(work, "lispect", cwd, env, ["lispect", "compile", "."])
                app = dest / "Lispect Emacs.app"
                subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
                exe = app / "Contents/MacOS/Emacs"
                with (work / "checks.log").open("x") as log:
                    for test in ("emacs-ascii-search", "emacs-char-lookup", "emacs-loop-memory"):
                        subprocess.run([exe, "-Q", "--batch", "-l", ROOT / "tests" / (test + ".el")],
                                       env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
            data = sample_program(exe, rounds)
            (work / (name + "-runtime.json")).write_text(json.dumps(data, indent=2))


def timing(work, key):
    data = (work / (key + ".time")).read_text()
    times = {name + "_s": float(t) for name, t in re.findall(r"^(real|user|sys) ([0-9.]+)$", data, re.M)}
    if len(times) != 3:
        raise ValueError(f"missing timing for {key}")
    times["max_rss_bytes"] = int(re.search(r"(\d+) +maximum resident set size", data)[1])
    return times


def report(work):
    log = (work / "lispect.log").read_text()
    for line in ("Native modules reused: 0, to compile: 177", "Installed and verified:",
                 "Verified native Lisp units:", "12000 heap symbols retained"):
        if line not in log:
            raise ValueError(f"missing clean build evidence: {line}")
    return {"archive_sha256": ARCHIVE, "configure": [*CONFIG, "CFLAGS=-O2"],
            "commands": {"make": "make", "lispect": "lispect compile ."},
            "build": {key: timing(work, key) for key in ("autogen", "configure", "make", "lispect")},
            "runtime": {key: json.loads((work / (key + "-runtime.json")).read_text())
                        for key in ("make", "lispect")},
            "checks": (work / "checks.log").read_text().splitlines()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("work", type=Path)
    parser.add_argument("--rounds", default=12, type=int)
    parser.add_argument("--report", action="store_true", help="read saved measurements without rebuilding")
    args = parser.parse_args()
    if args.rounds < 1 or sha256(args.archive.read_bytes()).hexdigest() != ARCHIVE:
        parser.error("expected positive rounds and the matching Emacs 31.1.90 archive")
    work = args.work.resolve()
    if not args.report:
        if not (ROOT / "target/arm64/lispect").is_file():
            parser.error("build the checkout's ARM64 CLI first")
        build(args.archive.resolve(), work, args.rounds)
    print(json.dumps(report(work), indent=2))
