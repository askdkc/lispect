"""Check Apple's +0/+1 ARC contract in linked Objective-C and Swift programs."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import platform
import re
import runpy
from statistics import median
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
SOURCE = Path(__file__).resolve().parent / "ownership/returns"
NATIVE = runpy.run_path(str(ROOT / "tools/native-unit.py"))
VARIANTS = ("apple", "lispect", "lto")


def output(*args):
    return subprocess.check_output(args, text=True, timeout=120).strip()


def sha(path):
    return sha256(path.read_bytes()).hexdigest()


def build(unit, work):
    header, factory, objc, swift, main_m, main_s = [
        SOURCE / name for name in ("Token.h", "Token.m", "Calls.m", "Calls.swift", "Driver.m", "main.swift")]
    cc = ["clang", "-O3", "-fobjc-arc"]
    sc = ["swiftc", "-O", "-import-objc-header", header]
    module = work / "UseToken.swiftmodule"
    binaries, report = {}, {}

    def compile_to(name, *args):
        path = work / name
        subprocess.run([*args, "-o", path], cwd=work, check=True, timeout=120)
        return path

    tokens = compile_to("token.o", *cc, "-c", factory)
    tokens_lto = compile_to("token-lto.o", *cc, "-flto=full", "-c", factory)
    for lang in ("swift", "objc"):
        directory = work / lang
        directory.mkdir()
        if lang == "swift":
            calls = [*sc, "-parse-as-library", "-module-name", "UseToken"]
            apple = compile_to("swift-apple.o", *calls, "-emit-object", "-emit-module",
                               "-emit-module-path", module, swift)
            main = compile_to("swift-main.o", *sc, "-I", work, "-c", main_s)
            ir = compile_to("swift.ll", *calls, "-emit-ir", swift)
            lto = compile_to("swift-lto.o", *calls, "-lto=llvm-full", "-emit-object", swift)
            main_lto = compile_to("swift-main-lto.o", *sc, "-I", work, "-lto=llvm-full", "-c", main_s)
            linker, lto_flags = ["swiftc"], ["-O", "-lto=llvm-full"]
        else:
            apple = compile_to("objc-apple.o", *cc, "-c", objc)
            main = compile_to("objc-main.o", *cc, "-c", main_m)
            ir = compile_to("objc.ll", *NATIVE["clang_ir_command"]("clang", cc[1:], objc, "-")[:-2])
            lto = compile_to("objc-lto.o", *cc, "-flto=full", "-c", objc)
            main_lto = compile_to("objc-main-lto.o", *cc, "-flto=full", "-c", main_m)
            linker, lto_flags = ["clang"], ["-O3", "-flto=full"]
        raw = ir.read_bytes()
        packet = subprocess.check_output([unit, "--import-checked"], input=raw, env={"PATH": "/nonexistent"})
        program, facts, _ = NATIVE["checked_module"](raw.decode(), ir, packet)
        if len(facts.splitlines()) != 3:
            raise ValueError("incomplete ARC module")
        obj = directory / "calls.o"
        subprocess.run([unit, "--unit", "-", obj], input=program, env={"PATH": "/nonexistent"}, check=True)
        binaries[lang] = {}
        for variant, caller in (("apple", apple), ("lispect", obj), ("lto", lto)):
            objects = [tokens_lto, main_lto] if variant == "lto" else [tokens, main]
            options = lto_flags if variant == "lto" else []
            binaries[lang][variant] = compile_to(directory / variant, *linker, *options,
                                                  "-framework", "Foundation", *objects, caller)
        report[lang] = dict(apple_caller_sha256=sha(apple), direct_caller_sha256=sha(obj),
                            common_main_sha256=sha(main), common_factory_sha256=sha(tokens))
    return binaries, report


def inspect(exe):
    # Audit the final linked code. On current systems the no-marker
    # objc_claim... convention is also valid. A Swift tail claim can
    # have callee-save restores between the marker and the tail branch.
    rows = output("otool", "-tvV", exe).splitlines()
    evidence = {}
    for selector in ("issue:", "different:", "newItem:"):
        sites = []
        for i, row in enumerate(rows):
            if not re.search(r'\bbl\s+"?_objc_msgSend\$' + selector + r'"?$', row):
                continue
            adjacent = rows[i+1]
            marker = re.search(r'\bmov\s+x29, x29$', adjacent)
            claim = "_objc_claimAutoreleasedReturnValue" in adjacent
            end = i+1
            if selector == "newItem:":
                if marker or claim or "_objc_retainAutoreleasedReturnValue" in adjacent:
                    raise ValueError("claim after a +1 family call")
            elif marker:
                end += 1
                while end < i+6 and re.search(r'\bldp\s+x\d+, x\d+, \[sp', rows[end]):
                    end += 1
                if "_objc_retainAutoreleasedReturnValue" not in rows[end]:
                    raise ValueError("missing retain after marker")
            elif not claim:
                raise ValueError("instruction inserted before ARC marker or claim")
            sites.append([re.sub(r'0x[0-9a-f]+ ; symbol stub for: ', '', s[17:]) for s in rows[i:end+1]])
        if not sites:
            raise ValueError(f"expected a live message send for {selector} in {exe.name}")
        evidence[selector] = sites
    return evidence


def order(ids):
    acc = 0
    for i in ids:
        acc = (acc * 257 + i) & ((1 << 64) - 1)
    return acc


def measure(binaries, count, rounds):
    results = {}
    expected = [count * (count - 1) // 2, count, order(range(count))]
    for language, targets in binaries.items():
        nested = [2000, 2000, order([2, 1] * 1000)]
        evidence = {}
        for name, exe in targets.items():
            if list(map(int, output(exe).split())) != nested:
                raise ValueError(f"weak references or destruction order changed: {exe}")
            evidence[name] = inspect(exe)
        record = results[language] = {"nested": nested, "instructions": evidence}
        for kind, options in (("plus_zero", []), ("plus_one", ["owned"])):
            samples = {name: [] for name in VARIANTS}
            for i in range(-1, rounds):
                first = i % 3
                for name in VARIANTS[first:] + VARIANTS[:first]:
                    *received, duration = map(int, output(targets[name], str(count), *options).split())
                    if received != expected or duration <= 0:
                        raise ValueError(f"wrong sum, release count before pool drain, or order: {name}")
                    if i >= 0:
                        samples[name].append(duration / 1e6)
            typical = {k: median(v) for k, v in samples.items()}
            record[kind] = dict(expected=expected, samples_ms=samples, median_ms=typical,
                                speed_vs_apple=typical["apple"] / typical["lispect"],
                                speed_vs_lto=typical["lto"] / typical["lispect"])
    return results


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--unit", type=Path, default=ROOT / "target/arm64/lispect-unit")
    ap.add_argument("--rounds", type=int, default=18)
    ap.add_argument("--count", type=int, default=100_000)
    args = ap.parse_args()
    if not 1 <= args.count <= 10_000_000 or args.rounds < 3 or args.rounds % 3:
        ap.error("expected positive count up to ten million and a positive multiple of three rounds")
    unit = args.unit.resolve(strict=True)
    info = dict(unit_sha256=sha(unit), script_sha256=sha(Path(__file__)), count=args.count, rounds=args.rounds,
                host=platform.mac_ver()[0], arch=platform.machine(), clang=output("clang", "--version").splitlines()[0],
                swift=output("swiftc", "--version"), sources={p.name: sha(p) for p in sorted(SOURCE.iterdir()) if p.is_file()})
    with tempfile.TemporaryDirectory(prefix="lispect-arc-") as tmp:
        exes, objects = build(unit, Path(tmp))
        info.update(objects=objects, results=measure(exes, args.count, args.rounds))
    print(json.dumps(info, indent=2))


if __name__ == "__main__":
    main()
