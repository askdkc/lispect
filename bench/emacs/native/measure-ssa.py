"""Measure Darwin __text for every port unit with each supplied Lispect emitter."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import runpy
import subprocess
import tempfile


def measure(emitter, port, sources, providers, bind_arrays, jobs):
    with tempfile.TemporaryDirectory() as tmp:
        def emit(src):
            dest = Path(tmp) / src.relative_to(port).with_suffix(".o")
            dest.parent.mkdir(parents=True, exist_ok=True)
            data = src.read_bytes()
            if src in providers:
                data = bind_arrays(data, providers[src])
            patch = ["emacs/closure-dispatch.lisp"] if src.name == "eval.lisp" else []
            subprocess.run([emitter, "--unit", "-", dest, *patch], input=data,
                           env={"PATH": "/nonexistent"}, check=True)
            return dest

        with ThreadPoolExecutor(jobs) as pool:
            objects = list(pool.map(emit, sources))
        # size is only an observer. It never participates in code generation.
        output = subprocess.check_output(["size", "-m", *objects], text=True)
        sizes = [int(line.split()[3]) for line in output.splitlines()
                 if line.strip().startswith("Section (__TEXT, __text):")]
        if len(sizes) != len(objects):
            raise ValueError(f"expected {len(objects)} code sections, got {len(sizes)}")
        return {"emitter": str(emitter), "units": len(objects), "text_bytes": sum(sizes)}


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("emitters", nargs="+", type=Path)
    cli.add_argument("--jobs", type=int, default=4)
    args = cli.parse_args()
    port = Path("ports/emacs-31.1.90")
    sources = [port / line.split()[0] for line in (port / "units").read_text().splitlines()]
    unit = runpy.run_path("tools/native-unit.py")
    providers = unit["array_links"]((port / "core").glob("*.lisp"))
    for emitter in args.emitters:
        result = measure(emitter.resolve(strict=True), port, sources, providers,
                         unit["bind_arrays"], args.jobs)
        result["emitter"] = str(emitter)
        print(json.dumps(result), flush=True)
