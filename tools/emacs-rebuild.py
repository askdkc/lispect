"""Rebuild a trusted native-block tree from its Lispect files only."""
from collections import namedtuple
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from hashlib import sha256
from pathlib import Path
import argparse
import fcntl
import json
import os
import re
import runpy
import shutil
import subprocess
import sys
import tempfile


def objects(directory):
    names = (directory / "objects.txt").read_text().splitlines()
    if not names or len(names) != len(set(names)) or any(
            not re.fullmatch(r'[a-zA-Z0-9_][a-zA-Z0-9_-]*\.o', n) for n in names):
        raise ValueError("invalid object list")
    return names


# A job lowers exactly one Lispect input set to IR or assembly. All groups
# cross the same barrier before clang or the assembler can create objects.
Job = namedtuple("Job", "obj output sources lower command")
IMPORT = Path(__file__).with_name("emacs-unit.py")
verify_guards = runpy.run_path(str(IMPORT))["without_spans"]


def unit_jobs(compiler, source, dest, closure_dispatch=None):
    names = objects(source)
    dest.mkdir(parents=True, exist_ok=True)
    save(dest / "objects.txt", "".join(n + "\n" for n in names).encode())
    for name in names:
        inputs = [source / Path(name).with_suffix(".lisp")]
        if closure_dispatch and name == "eval.o":
            inputs.append(closure_dispatch)
        flags = ["-O3" if name == "alloc.o" else "-O2"]
        if name in ("alloc.o", "pdumper.o"):
            flags.append("-flto=thin")
        cmd = ["clang", *flags, "-Xclang", "-llvm-verify-each", "-x", "ir", "-c"]
        yield Job(dest / name, dest / Path(name).with_suffix(".native.ll"), inputs,
                  lambda paths=inputs: subprocess.check_output([compiler, *paths], stderr=subprocess.PIPE),
                  cmd)


def save(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        tmp.write(data)
    Path(tmp.name).replace(path)


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def key(data):
    return sha256(json.dumps(data, sort_keys=True).encode()).hexdigest()


def backend_environment():
    # Pass only build settings. Editor session IDs and unrelated shell
    # variables must not cause a full recompile on every invocation.
    keys = ("PATH", "HOME", "TMPDIR", "SDKROOT", "DEVELOPER_DIR", "TOOLCHAINS",
            "MACOSX_DEPLOYMENT_TARGET", "ARCHFLAGS", "SOURCE_DATE_EPOCH")
    return {k: os.environ[k] for k in keys if k in os.environ}


def toolchain(env):
    paths = []
    for program in ("clang", "as"):
        path = shutil.which(program)
        if not path:
            raise ValueError(f"missing native tool: {program}")
        paths.append(Path(path))
    return key([env, [(str(p.resolve()), digest(p)) for p in paths],
                subprocess.check_output(["clang", "--version"], text=True, env=env)])


def run_jobs(build, tasks, jobs, tools):
    if not 1 <= jobs <= 64:
        raise ValueError("jobs must be 1..64")
    state = build / "native.json"
    report = build / "native-errors.json"
    old = json.loads(state.read_text()) if state.is_file() else {}

    def frontend():
        return key([digest(path) for path in [Path(__file__), IMPORT, *tools]])

    version = frontend()
    tasks = list(tasks)
    records = {str(t.obj.relative_to(build)): (t, {}) for t in tasks}
    if len(tasks) != len(records):
        raise ValueError("duplicate native output")

    def inputs(task):
        return key([version, [(str(p), digest(p)) for p in task.sources]])

    def lower(name, task, row):
        before = old.get(name, {})
        row["source"] = inputs(task)
        if (row["source"] == before.get("source") and task.output.is_file()
                and digest(task.output) == before.get("ir")):
            row.update(before)
            return True
        data = task.lower()
        if not data:
            raise ValueError("empty native output")
        if task.output.suffix == ".ll":
            verify_guards(data.decode())
        save(task.output, data)
        row["ir"] = sha256(data).hexdigest()
        return False

    def compile_one(name, task, row):
        before = old.get(name, {})
        row["backend"] = key([backend, task.command, task.output.name, row["ir"]])
        if (row["backend"] == before.get("backend") and task.obj.is_file()
                and task.obj.stat().st_size and digest(task.obj) == before.get("object")):
            row["object"] = before["object"]
            return True
        row.pop("object", None)
        tmp = task.obj.with_suffix(".o.tmp")
        try:
            subprocess.run([*task.command, task.output.name, "-o", tmp.name],
                           cwd=task.obj.parent, env=env, stderr=subprocess.PIPE, check=True)
            if not tmp.stat().st_size:
                raise ValueError("empty native object")
            tmp.replace(task.obj)
            row["object"] = digest(task.obj)
        finally:
            tmp.unlink(missing_ok=True)
        return False

    def validate(name, task, row):
        # Do not link a mixture of revisions if the checkout was edited
        # while the worker pool was running. Discard suspect cache entries.
        if (inputs(task) != row["source"] or digest(task.output) != row["ir"]
                or digest(task.obj) != row["object"]):
            row.clear()
            raise ValueError("input or native output changed during compilation")
        return True

    def phase(label, action):
        errors = {}
        reused = 0
        with ThreadPoolExecutor(max_workers=jobs) as pool:
            futures = {n: pool.submit(action, n, *item) for n, item in records.items()}
            for name, future in futures.items():
                try:
                    reused += int(future.result())
                except (OSError, ValueError, subprocess.CalledProcessError) as exc:
                    stderr = getattr(exc, "stderr", None)
                    errors[name] = stderr.decode(errors="replace").strip() if stderr else str(exc)
        save(state, json.dumps({n: r for n, (_, r) in records.items()}, indent=2).encode())
        save(report, json.dumps(errors, indent=2).encode())
        stats = f"{reused} reused" if label != "verify" else f"{reused} verified"
        print(f"Native {label}: {len(tasks)} total, {stats}, {len(errors)} failed", flush=True)
        if errors:
            for name, message in errors.items():
                print(f"{name}: {message}", file=sys.stderr)
            raise ValueError(f"native {label} failed, see {report}")

    phase("preflight", lower)
    env = backend_environment()
    backend = toolchain(env)
    phase("compile", compile_one)
    phase("verify", validate)
    if frontend() != version or toolchain(env) != backend:
        raise ValueError("native compiler changed during build")


@contextmanager
def prepare(dest, source):
    marker = dest / "native.pending"
    if not dest.exists():
        dest.mkdir(parents=True)
        marker.write_text(str(source.resolve()))
    if not marker.is_file() or marker.read_text() != str(source.resolve()):
        raise ValueError("use a new destination or the same pending native build")
    with marker.open() as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if not marker.exists():
            raise ValueError("native build already published")
        yield marker


def rebuild(compiler, source, dest, jobs, *, closure_dispatch=None):
    with prepare(dest, source):
        run_jobs(dest, unit_jobs(compiler, source, dest, closure_dispatch), jobs, [compiler])


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("compiler", type=Path)
    cli.add_argument("source", type=Path)
    cli.add_argument("dest", type=Path)
    cli.add_argument("jobs", type=int, default=6, nargs="?")
    a = cli.parse_args()
    try:
        rebuild(a.compiler.resolve(), a.source.resolve(), a.dest.resolve(), a.jobs)
    except (OSError, ValueError) as exc:
        cli.error(str(exc))
