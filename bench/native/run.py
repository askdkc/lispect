"""Run from a checkout with python3 bench/native/run.py after make bootstrap."""
import hashlib, json, os, platform, shutil, statistics, sys, time
from pathlib import Path
from tempfile import TemporaryDirectory
from subprocess import check_output, check_call

here = Path(__file__).resolve().parent
root = here.parents[1]
compiler = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else root / "target/arm64/lispect"
sources = {"mix": here.parent / "mix.lisp", "volume": here.parent / "solid/volume.lisp"}
output_file = root / "target/native-results.json"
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
with TemporaryDirectory() as wd:
    work = Path(wd)
    (work / "z3").symlink_to(z3)
    env = dict(os.environ, PATH=str(work))
    for name,args,expected,divisor in [
        ("mix", ["100000000"], 214747980183327845, 1),
        ("volume", ["8","112","28"], 4512404, 1),
        ("fib", ["32"], 2178309, 1),
        ("batch", ["256"], None, 256),
    ]:
        exe = {"Lispect":work/"native", "C":work/"cc"}
        inputs = [here/(name+".c")]
        if name=="batch":
            inputs.append(here/"tuned.c")
        check_call(["clang", *flags, *inputs, "-o", exe["C"]])
        check_call([compiler,"build","--arm64",sources.get(name, here / (name + ".lisp")),"-o",exe["Lispect"]],
                   cwd=work,env=env)
        if expected is None:
            expected = int(check_output([exe["C"],*args]))
            # Prefix sums check each of the 16 distinct inputs.
            for n in range(1,17):
                if check_output([exe["C"],str(n)]) != check_output([exe["Lispect"],str(n)]):
                    raise ValueError(("batch mismatch", n))
        times = {k:[] for k in exe}
        for trial in range(report["runs"]+1):
            for k in list(exe)[::(-1)**trial]:
                start = time.perf_counter_ns()
                output = check_output([exe[k],*args],cwd=work,env=env)
                ms = (time.perf_counter_ns()-start)/1e6/divisor
                if int(output) != expected:
                    raise ValueError((name,k,args,output,expected))
                if trial:
                    times[k].append(ms)
        medians={k:statistics.median(v) for k,v in times.items()}
        ratio=medians["C"]/medians["Lispect"]
        print(name,medians,round(ratio,3),flush=True)
        report["samples"][name]=dict(args=args,answer=expected,ms_per_item=times,
                                   median_ms=medians,speedup=ratio,items_per_process=divisor)
output_file.write_text(json.dumps(report,indent=2)+"\n")
