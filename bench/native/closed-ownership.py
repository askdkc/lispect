"""Run the closed-link Apple ownership cases through the public Lispect command.

The compiler receives the same provider, consumer and entry point for both
products. Time batches of calls with changing inputs. Never divide a
single folded loop by a clock tick.
"""
import argparse
from collections import Counter
from hashlib import sha256
import json
import os
from pathlib import Path
import platform
import re
import signal
from statistics import median, quantiles
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
DATA = Path(__file__).resolve().parent / "ownership/closed"
CASES = json.loads((DATA / "cases.json").read_text())
TRAPS = {
    "array-access": ("negative", "upper"), "array-literal": ("trap",), "cow": ("trap",),
    "enum-take": ("trap",), "keypath-write": ("conflict",), "modify-coroutine": ("conflict",),
    "read-coroutine": ("trap",), "noescape-check": ("trap",),
    "unowned-field": ("dangling",),
}


def sha(path):
    return sha256(path.read_bytes()).hexdigest()


def output(*cmd):
    return subprocess.check_output(cmd, timeout=120, text=True).strip()


def swift_driver(text, name, setup, call):
    # Keep the original checks. The extra mode surrounds many public
    # calls with one timer, including when the inner loop disappears.
    text = text.replace("import Glibc", "import Darwin")
    extra = (DATA / "ThrowAudit.inc").read_text() if name == "error-box" else ""
    op = call if name == "any-destroy" else f"result &+= ({call}) &* (1 + (i & 7))"
    body = f"""
    {setup}
    var result = 0
    let start = DispatchTime.now().uptimeNanoseconds
    for i in 0..<count {{
        let n = offset + (i & 31)
        {op}
    }}
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    print(result, elapsed)
"""
    args = 'CommandLine.arguments'
    mode = f'{args}.count == 4 && {args}[1] == "measure"'
    if name == "async":
        entry = "Task.detached {"
        inject = f"""
  if {mode} {{
    let count = Int({args}[2])!, offset = Int({args}[3])!
    {body}
    exit(0)
  }}
"""
        return text.replace(entry, entry + inject)
    prototype = f"""
import Darwin
{extra}
@inline(never)
func measuredBatch(_ count: Int, _ offset: Int) {{
{body}
}}
if {mode} {{
    measuredBatch(Int({args}[2])!, Int({args}[3])!)
    exit(0)
}}
"""
    return text.replace('import Dispatch', 'import Dispatch\n' + prototype, 1)


def objc_driver(text, name, setup, call):
    extra = (DATA / "Reentrant.inc").read_text() if name == "objc-strong-store" else ""
    check = "if (reentrant()) return 90;" if extra else ""
    if name == 'objc-weak-nil':
        check += 'if (loop(-1) || loop(0)) return 91;'
    op = call if extra else "value = " + call
    return "#define main original_main\n" + text + f"""
#undef main
{extra}
int main(int argc, char **argv) {{
  @autoreleasepool {{
    if (argc == 1) {{
      {check}
      return original_main(argc, argv);
    }}
    if (argc != 4) return original_main(argc, argv);
    const uint64_t count = strtoull(argv[2], NULL, 10);
    const uint64_t offset = strtoull(argv[3], NULL, 10);
    {setup}
    uint64_t sum = 0;
    const uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    for (uint64_t i = 0; i < count; ++i) {{
      const uint64_t n = offset + (i & 31);
      uint64_t value;
      {op};
      sum += value * (1 + (i & 7));
    }}
    uint64_t elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start;
    printf("%llu %llu\\n", (unsigned long long)sum, (unsigned long long)elapsed);
    return 0;
  }}
}}
"""


def prepare(name, directory):
    directory.mkdir(parents=True, exist_ok=True)
    objc = name.startswith("objc-")
    n, kind, setup, call = CASES[name]
    content = (DATA / (name + ".case")).read_text()
    files = re.split(r"^// FILE (\w+\.(?:swift|m))\n", content, flags=re.M)
    if len(files) != 7 or files[0]:
        raise ValueError("expected three source sections in " + name)
    sources = []
    for i in (1, 3, 5):
        path, raw = directory / files[i], files[i+1]
        if i == 5:
            raw = (objc_driver if objc else swift_driver)(raw, name, setup, call)
        if not path.is_file() or path.read_text() != raw:
            path.write_text(raw)
        sources.append(path)
    options = []
    if objc:
        (directory / "Test.h").write_text('#import <Foundation/Foundation.h>\n#define Test NSObject\n')
        if name in ("objc-origin", "objc-strong-store"):
            options += ["--mrc", DATA / "Legacy.m"]
    return sources, options


def validate(name, exes):
    args = [] if name.startswith("objc-") else ["check"]
    messages = [output(x, *args) for x in exes]
    if messages[0] != messages[1] or ("65536" if name == "anyhashable" else "1000") not in messages[0]:
        raise ValueError(f"result or lifetime mismatch for {name}: {messages}")
    traps = {}
    for case in TRAPS.get(name, ()):
        expected = {"conflict": (signal.SIGABRT, b"Simultaneous accesses"),
                    "dangling": (signal.SIGABRT, b"unowned reference")}.get(case, (signal.SIGTRAP, b""))
        if name == "read-coroutine":
            expected = signal.SIGABRT, b"Simultaneous accesses"
        elif name == "noescape-check":
            expected = signal.SIGTRAP, b"bad(_:)"
        for exe in exes:
            p = subprocess.run([exe, case], capture_output=True, timeout=15)
            if p.returncode != -expected[0] or expected[1] not in p.stderr:
                raise ValueError(f"missing required {case} failure in {exe}")
        traps[case] = expected[0].name
    if name == "any-destroy":
        for x in exes:
            if output(x, "fresh") != "49995000 0":
                raise ValueError("destruction count mismatch")
    if name == "error-box":
        for x in exes:
            if output(x, "auditThrows") != "10000 49995000":
                raise ValueError("typed throw handler count or payload mismatch")
        messages[0] += ", 10000 typed throw callbacks, payload sum 49995000"
    return messages[0], traps


def compare(exes, calls, offset, count):
    raw = [[], []]
    checksum = None
    for k in range(-2, count):
        for index in (k % 2, 1 - k % 2):
            answer, ns = map(int, output(exes[index], "measure", str(calls), str(offset)).split())
            if checksum is None:
                checksum = answer
            if answer != checksum or ns <= 0:
                raise ValueError(f"batch mismatch in {exes[index]}")
            if k >= 0:
                raw[index].append(ns)
    paired = [a / b for a, b in zip(*raw)]
    # A cancelled loop can finish in one timer read. Such a measurement
    # is not an adequate basis for a numerical speed claim.
    resolved = min(map(min, raw)) >= 10_000
    wins = sum(r > 1 for r in paired)
    return dict(checksum=checksum, calls=calls, offset=offset, samples_ns=dict(apple=raw[0], lispect=raw[1]),
                median_ns=dict(apple=median(raw[0]), lispect=median(raw[1])), wins=wins,
                paired_speed=median(paired) if resolved else None,
                paired_q1=quantiles(paired, method="inclusive")[0] if resolved else None)


def one(name, work, cli, unit, rounds, calls):
    here = work / name
    inputs, options = prepare(name, here)
    reference, target = here / "apple", here / "lispect"
    info = json.loads(output(cli, "compile", *inputs, "--arm64", "--json", "--unit", unit,
                             *options, "--reference", reference, "-o", target))
    number, kind, _, _ = CASES[name]
    sites = Counter()
    for found in info["sites"].values():
        sites.update(found)
    if set(sites) != {kind} or not sites[kind] or info["executable_sha256"] != sha(target):
        raise ValueError(f"wrong specialization for {name}: {sites}")
    exes = [reference, target]
    message, traps = validate(name, exes)
    offset = 256 if name == "array-access" else 16
    result = compare(exes, calls, offset, rounds)
    if info["reference_sha256"] != sha(reference) or info["executable_sha256"] != sha(target):
        raise ValueError("executable changed during timing")
    return dict(number=number, sites=dict(sites), build=info, check=message, traps=traps, **result)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--cli", type=Path, default=ROOT / "target/arm64/lispect")
    ap.add_argument("--unit", type=Path, default=ROOT / "target/arm64/lispect-unit")
    ap.add_argument("--rounds", type=int, default=16)
    ap.add_argument("--calls", type=int, default=32768)
    ap.add_argument("--case", action="append", choices=CASES)
    args = ap.parse_args()
    if args.rounds < 4 or args.rounds % 2 or not 1024 <= args.calls <= 1_000_000:
        ap.error("expected an even number of rounds >= 4 and 1024..1000000 calls")
    cli, unit = args.cli.resolve(strict=True), args.unit.resolve(strict=True)
    os.environ["SWIFT_BACKTRACE"] = "disable"
    info = dict(cli_sha256=sha(cli), unit_sha256=sha(unit), script_sha256=sha(Path(__file__)),
                host=platform.mac_ver()[0], arch=platform.machine(), rounds=args.rounds,
                swift=output("swiftc", "--version"), clang=output("clang", "--version").splitlines()[0],
                sources={f.name: sha(f) for f in sorted(DATA.iterdir()) if f.is_file()},
                implementation={p: sha(ROOT / "tools" / p) for p in
                                ("ownership-build.py", "objc-closed.py")})
    info["implementation"].update({f"lispect_sil/{p.name}": sha(p) for p in sorted((ROOT / "tools/lispect_sil").glob("*.py"))})
    with tempfile.TemporaryDirectory(prefix="lispect-ownership-") as stage:
        info["results"] = {n: one(n, Path(stage), cli, unit, args.rounds, args.calls)
                           for n in (args.case or CASES)}
    if sha(unit) != info["unit_sha256"]:
        raise ValueError("unit compiler changed during measurement")
    print(json.dumps(info, indent=2))


if __name__ == "__main__":
    main()
