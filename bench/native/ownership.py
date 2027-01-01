"""Compile two small, unchanged Apple sources and time their calls from fixed clients."""
import argparse
import hashlib
import json
import platform
import runpy
from pathlib import Path
from statistics import median
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = Path(__file__).with_suffix("")
APPLE = runpy.run_path(str(ROOT / "tools/apple-compile.py"))
SIL = runpy.run_path(str(ROOT / "tools/swift-ownership.py"))


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def output(*cmd):
    return subprocess.check_output(cmd, text=True, timeout=90).strip()


def run(*cmd):
    subprocess.run(cmd, check=True, stdout=subprocess.PIPE, timeout=90)


def rounds(callback, count, names):
    samples = {k: [] for k in names}
    for i in range(-1, count):
        first = max(0, i) % len(names)
        for name in names[first:] + names[:first]:
            value = callback(name)
            if i >= 0:
                samples[name].append(value)
    times = {k: median(data) for k, data in samples.items()}
    return dict(median_ms=times, speed_vs_apple=times["apple"] / times["lispect"],
                samples_ms=samples)


def measure(unit, work, language, compile_rounds, run_rounds, n):
    swift = language == "swift"
    ext = ".swift" if swift else ".m"
    src, client = [FIXTURES / (name + ext) for name in ("Objects", "Client")]
    flags = ["swiftc", "-O"] if swift else ["clang", "-O2", "-fobjc-arc"]
    driver = ["swiftc"] if swift else ["clang", "-fobjc-arc", "-framework", "Foundation"]
    common = work / "client.o"
    run(*flags, *(["-module-name", "Consumer"] if swift else []), "-c", client, "-o", common)
    names = ["apple", "lispect"]
    stage = work / "stage"
    stage.mkdir()
    objects = {name: work / f"{name}.o" for name in names}

    def build(name):
        obj = stage / ("next.o" if swift or name == "apple" else "program")
        start = time.perf_counter_ns()
        if name == "frontend":
            sdk = output("xcrun", "--sdk", "macosx", "--show-sdk-path")
            run("swiftc", "-frontend", "-sdk", sdk, "-O", "-parse-as-library", "-module-name",
                "main", "-c", src, "-o", obj)
        elif name == "apple":
            library = ["-parse-as-library", "-module-name", "main"] if swift else []
            run(*flags, *library, "-c", src, "-o", obj)
        elif swift:
            if APPLE["swift_object"](src, stage, unit, obj) is not None:
                raise ValueError("ownership SIL path declined the benchmark")
        else:
            run(unit, "--compile-c", stage, src, "--arm64", "-c")
        obj.replace(work / f"{name}.o")
        return (time.perf_counter_ns() - start) / 1e6

    # Compilation is measured from source to object, with the command
    # launcher already loaded. Link and run only the final objects.
    compilation = rounds(build, compile_rounds, names + (["frontend"] if swift else []))
    if swift:
        times = compilation["median_ms"]
        compilation["speed_vs_frontend"] = times["frontend"] / times["lispect"]
    evidence = {}
    for name, obj in objects.items():
        run(*driver, common, obj, "-o", work / name)
        reloc = output("otool", "-rv", obj)
        evidence[name] = dict(bytes=obj.stat().st_size, sha256=digest(obj),
                              relocations={symbol: sum(l.endswith(" " + symbol) for l in reloc.splitlines())
                                           for symbol in ("_objc_retain", "_objc_release", "_objc_loadWeakRetained",
                                                          "_swift_unknownObjectRetain", "_swift_unknownObjectRelease")})
    audit = None
    if swift:
        _, audit = SIL["lower"]((stage / "input.sil").read_text())
    expected = (12 if swift else 21, n + n // 2)

    def execute(name):
        lifecycle, checksum, ns = map(int, output(work / name, str(n)).split())
        if (lifecycle, checksum) != expected or ns <= 0:
            raise ValueError(f"lifetime or result mismatch in {name}")
        return ns / 1e6

    runtime = rounds(execute, run_rounds, names)
    return dict(producer_sha256=digest(src), client_sha256=digest(client),
                client_object_sha256=digest(common), iterations=n, checks=expected,
                source_to_object=compilation, execution=runtime, ownership=audit, objects=evidence)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--unit", type=Path, default=ROOT / "target/arm64/lispect-unit")
    parser.add_argument("--iterations", type=int, default=2_000_000)
    parser.add_argument("--compile-rounds", type=int, default=6)
    parser.add_argument("--rounds", type=int, default=18)
    args = parser.parse_args()
    if (not 1 <= args.iterations <= 100_000_000 or args.rounds < 2 or args.rounds % 2
            or args.compile_rounds < 6 or args.compile_rounds % 6):
        parser.error("require 1..100 million iterations, even runtime rounds, and compile rounds divisible by six")
    unit = args.unit.resolve(strict=True)
    report = dict(host=platform.mac_ver()[0], architecture=platform.machine(),
                  unit_sha256=digest(unit), swift_frontend_sha256=digest(ROOT / "tools/swift-ownership.py"),
                  clang=output("clang", "--version").splitlines()[0], swift=output("swiftc", "--version"),
                  script_sha256=digest(Path(__file__)), rounds=args.rounds, compile_rounds=args.compile_rounds)
    for language in ("objc", "swift"):
        with tempfile.TemporaryDirectory(prefix="lispect-ownership-") as temp:
            report[language + "_results"] = measure(unit, Path(temp), language, args.compile_rounds,
                                                   args.rounds, args.iterations)
    if report["unit_sha256"] != digest(unit):
        raise ValueError("Lispect changed during timing")
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
