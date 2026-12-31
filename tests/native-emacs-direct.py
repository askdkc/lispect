"""Replay the original 181 C/Objective-C translations with only Lispect as toolchain."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
import argparse
import json
import runpy
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PORT = ROOT / "ports/emacs-31.1.90"
native = runpy.run_path(str(ROOT / "tools/native-unit.py"))
symbol_modules = runpy.run_path(str(ROOT / "tests/native-emacs-tree.py"))["symbol_modules"]


def replay(src, dest, host, jobs):
    rows = json.loads((src / "verified.json").read_text())
    expected = {(name, str(Path(lp).with_suffix(".o")))
                for lp, name, _ in (row.split() for row in (PORT / "units").read_text().splitlines())}
    expected.update((f"src/{name}.c", f"core/{name}.o")
                    for name in ("region-cache", "sort", "dynlib", "terminfo"))
    if len(rows) != len(expected) or {(r["source"], r["object"]) for r in rows} != expected:
        raise ValueError("source inventory differs from the Darwin port")
    if "\n" in str(dest):
        raise ValueError("invalid output directory")
    dest.mkdir(parents=True, exist_ok=False)
    env = {"PATH": "/nonexistent", "HOME": str(dest), "TMPDIR": str(dest)}
    for tool in ("object", "link"):
        subprocess.run([host, "run", "--arm64", "tools/emacs-prepare.lisp", tool, host, dest / tool],
                       cwd=ROOT, env=env, check=True)
    for group in ("core", "gnu", "helpers"):
        (dest / group).mkdir()
    providers = native["array_links"]((src / "core").glob("*.lir"))

    def emit(name, program):
        subprocess.run([dest / "object", "--unit", "-", dest / name], input=program, env=env, check=True)

    def compile_one(row):
        path = src / Path(row["object"]).with_suffix(".lir")
        program = path.read_bytes()
        if sha256(program).hexdigest() != row["ir"]:
            raise ValueError(f"changed native module: {path}")
        if path in providers:
            program = native["bind_arrays"](program, providers[path])
        if row["object"] == "core/alloc.o":
            program, guard = symbol_modules(ROOT / "emacs", program)
            emit("symbol-check.o", guard)
        emit(row["object"], program)

    with ThreadPoolExecutor(max_workers=jobs) as pool:
        list(pool.map(compile_one, rows))
    if providers != native["array_links"]((src / "core").glob("*.lir")):
        raise ValueError("external array providers changed")

    def link(name, objects, main=False):
        manifest = ["fingerprint"] if main else []
        manifest.extend(f"obj {dest / obj}" for obj in objects)
        manifest.extend(f"gnu {dest / row['object']}" for row in rows if row["object"].startswith("gnu/"))
        manifest.append((PORT / "libraries").read_text() if main else "lib /usr/lib/libSystem.B.dylib")
        subprocess.run([dest / "link", "-", dest / name], input="\n".join(manifest) + "\n",
                       text=True, check=True, env=env)

    core = [row["object"] for row in rows if row["object"].startswith("core/")]
    link("temacs", [*core, "symbol-check.o"], True)
    for name in ("emacsclient", "etags", "ebrowse", "movemail", "hexl", "make-docfile", "make-fingerprint"):
        link(name, [f"helpers/{name}.o"] + (["helpers/pop.o"] if name == "movemail" else []))
    env.update(EMACSLOADPATH=str(src / "lisp"), EMACSPATH=str(dest),
               EMACSDATA=str(src / "etc"), EMACSDOC=str(src / "etc"))
    result = subprocess.check_output([dest / "temacs", "--version"], env=env, text=True)
    if not result.startswith("GNU Emacs 31.1.90"):
        raise ValueError("unexpected editor version")
    print(f"Lispect ARM64: {len(rows)} upstream units, symbol guard, temacs and seven helpers")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("src", type=Path)
    parser.add_argument("dest", type=Path)
    parser.add_argument("--host", type=Path, default=ROOT / "target/arm64/lispect")
    parser.add_argument("-j", type=int, choices=range(1, 65), default=6)
    args = parser.parse_args()
    replay(args.src.resolve(), args.dest.resolve(), args.host.resolve(), args.j)
