"""Run from a checkout with python3 bench/native/run.py after make bootstrap."""
import argparse, hashlib, json, os, platform, shutil, statistics, time
from pathlib import Path
from tempfile import TemporaryDirectory
from subprocess import check_output, check_call

here = Path(__file__).resolve().parent
root = here.parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("compiler", type=Path, nargs="?", default=root / "target/arm64/lispect")
parser.add_argument("--cxx", action="store_true", help="also compile the same algorithms as C++20 and time the explicit NEON mix")
options = parser.parse_args()
compiler = options.compiler.resolve()
sources = {"mix": here.parent / "mix.lisp", "volume": here.parent / "solid/volume.lisp"}
output_file = root / "target" / ("native-cxx-results.json" if options.cxx else "native-results.json")
output_file.parent.mkdir(parents=True, exist_ok=True)
flags = ["-std=c11", "-O3", "-march=native"]
z3 = shutil.which("z3")
if not z3:
    raise SystemExit("Z3 is needed for the two volume benchmarks.")
report = dict(platform=platform.platform(),
              compiler_sha256=hashlib.sha256(compiler.read_bytes()).hexdigest(),
              cc=check_output(["clang", "--version"], text=True).splitlines()[0],
              cflags=flags, z3=check_output([z3,"--version"],text=True).strip(),
              runs=21, warmup=1, samples={})
if options.cxx:
    report.update(cxx=check_output(["clang++", "--version"], text=True).splitlines()[0],
                  cxxflags=["-x", "c++", "-std=c++20", *flags[1:]])
with TemporaryDirectory() as wd:
    work = Path(wd)
    (work / "z3").symlink_to(z3)
    env = dict(os.environ, PATH=str(work))
    cases = [
        ("mix", ["100000000"], 214747980183327845, 1),
        ("volume", ["8","112","28"], 4512404, 1),
        ("fib", ["32"], 2178309, 1),
        ("batch", ["256"], None, 256),
    ]
    if options.cxx:
        cases.append(("mix-neon", *cases[0][1:]))
    for name,args,expected,divisor in cases:
        source = "mix" if name == "mix-neon" else name
        exe = {"Lispect":work/source, "C":work/"cc"}
        inputs = [here/(source+".c")]
        extra = ["-DMIX_NEON"] if name == "mix-neon" else []
        if name=="batch":
            inputs.append(here/"tuned.c")
        check_call(["clang", *flags, *extra, *inputs, "-o", exe["C"]])
        if options.cxx:
            exe["C++"] = work / "cxx"
            check_call(["clang++", *report["cxxflags"], *extra, *inputs, "-o", exe["C++"]])
        # The explicit NEON variant changes only the two reference programs.
        if not exe["Lispect"].exists():
            check_call([compiler,"build","--arm64",sources.get(source, here / (source + ".lisp")),"-o",exe["Lispect"]],
                       cwd=work,env=env)
        if expected is None:
            expected = int(check_output([exe["C"],*args]))
            # Prefix sums check each of the 16 distinct inputs.
            for n in range(1,17):
                if len({check_output([path, str(n)]) for path in exe.values()}) != 1:
                    raise ValueError(("batch mismatch", n))
        times = {k:[] for k in exe}
        order = list(exe)
        for trial in range(report["runs"]+1):
            for k in order:
                start = time.perf_counter_ns()
                output = check_output([exe[k],*args],cwd=work,env=env)
                ms = (time.perf_counter_ns()-start)/1e6/divisor
                if int(output) != expected:
                    raise ValueError((name,k,args,output,expected))
                if trial:
                    times[k].append(ms)
            order = order[1:] + order[:1]
        medians={k:statistics.median(v) for k,v in times.items()}
        ratio=medians["C"]/medians["Lispect"]
        print(name,medians,round(ratio,3),flush=True)
        report["samples"][name]=dict(args=args,answer=expected,ms_per_item=times,
                                   median_ms=medians,speedup=ratio,items_per_process=divisor)
        if options.cxx:
            report["samples"][name].update(speedup_vs_cxx=medians["C++"]/medians["Lispect"],
                                           extra_flags=extra)
output_file.write_text(json.dumps(report,indent=2)+"\n")
