"""Rebuild a trusted native-block tree from its Lispect files only."""
from collections import namedtuple
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from hashlib import sha256
from io import BytesIO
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
Job = namedtuple("Job", "obj output sources lower command links", defaults=(None,))
IMPORT = Path(__file__).with_name("native-unit.py")
NATIVE = runpy.run_path(str(IMPORT))
verify_guards = NATIVE["without_spans"]
array_declarations = NATIVE["array_declarations"]
array_links = NATIVE["array_links"]
resolve_arrays = NATIVE["resolve_arrays"]
bind_arrays = NATIVE["bind_arrays"]
lower_unit = NATIVE["lower_unit"]


def unit_sources(source, names, closure_dispatch=None):
    paths = [source / Path(name).with_suffix(".lisp") for name in names]
    refs = array_links(paths) if source.name == "core" else {}
    for name, path in zip(names, paths):
        edge = [closure_dispatch] if closure_dispatch and name == "eval.o" else []
        links = refs.get(path, {})
        providers = sorted({entry[0] for entry in links.values()})
        yield name, [path, *edge, *providers], edge, links


def unit_jobs(compiler, source, dest, closure_dispatch=None):
    names = objects(source)
    dest.mkdir(parents=True, exist_ok=True)
    save(dest / "objects.txt", "".join(n + "\n" for n in names).encode())
    for name, inputs, edge, links in unit_sources(source, names, closure_dispatch):
        flags = ["-O3" if name == "alloc.o" else "-O2"]
        if name in ("alloc.o", "pdumper.o"):
            flags.append("-flto=thin")
        cmd = NATIVE["llvm_object_command"](flags)
        yield Job(dest / name, dest / Path(name).with_suffix(".native.ll"), inputs,
                  lambda paths=inputs, e=edge, refs=links: lower_unit(compiler, paths, e, refs),
                  cmd, links if source.name == "core" else None)


def save(path, data):
    # A frontend change can require rechecking every module while
    # producing identical IR. Leave identical regular files untouched.
    if (not path.is_symlink() and path.is_file() and path.stat().st_size == len(data)
            and path.read_bytes() == data):
        return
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
    keys = ("PATH", "HOME", "TMPDIR", "CLANG_MODULE_CACHE_PATH", "XDG_CACHE_HOME",
            "SDKROOT", "DEVELOPER_DIR", "TOOLCHAINS",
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


def frontend_key(tools):
    return key([digest(path) for path in [Path(__file__), IMPORT, *tools]])


def source_key(version, sources):
    return key([version, [(str(path), checksum) for path, checksum in sources]])


def job_key(version, paths, links=None, declarations=None):
    # The consumer receives only the provider's type and mutability via
    # bind_arrays. Each provider still has its own fully hashed build job.
    providers = {p for p, _, _ in links.values()} if links else set()
    inputs = []
    for i, path in enumerate(paths):
        if i == 0 and links is not None and declarations is not None:
            # Use the very bytes validated for this job, not another
            # filesystem pass which might see a different revision.
            data = path.read_bytes()
            declarations[path] = array_declarations(BytesIO(data))
            inputs.append((path, sha256(data).hexdigest()))
        elif i == 0 or path not in providers:
            inputs.append((path, digest(path)))
    if links:
        inputs.extend((path, [name.decode(), kind.decode(), ty.decode()])
                      for name, (path, kind, ty) in sorted(links.items()))
    return source_key(version, inputs)


def verify_array_links(tasks, declarations):
    # Include previously unbound references: their provider might have
    # appeared between graph construction and the first source hash.
    planned = {task.sources[0]: task.links for task in tasks if task.links}
    if resolve_arrays(declarations) != planned:
        raise ValueError("Array bindings changed during native compilation")


def seed_checked(build, version, source, program, generated):
    # Use exactly the buffers that passed the importer's independent
    # comparison. The normal job still rehashes both files before reuse.
    relative = Path(source.parent.name, source.with_suffix(".o").name)
    if relative == Path("core/eval.o"):
        # Closure dispatch is a second input supplied only at rebuild time.
        return None
    if source.parent.name == "core" and array_declarations(BytesIO(program))[1]:
        # The importer verifies a standalone unit. Its IR lacks the bounds
        # supplied by other units and would overwrite the guarded cache.
        # Let run_jobs resolve the graph before touching that cache entry.
        return None
    data = generated.encode()
    save(build / relative.with_suffix(".native.ll"), data)
    record = {"source": source_key(version, [(source, sha256(program).hexdigest())]),
              "ir": sha256(data).hexdigest()}
    return str(relative), record


def retain_backend(row, before):
    # Both a fresh import and a repeated lowering can yield identical IR.
    # Keep only a candidate. compile_one checks flags and actual object bytes.
    if row["ir"] == before.get("ir") and "object" in before and "backend" in before:
        row.update(backend=before["backend"], object=before["object"])


def run_jobs(build, tasks, jobs, tools, *, partial=False):
    if not 1 <= jobs <= 64:
        raise ValueError("jobs must be 1..64")
    state = build / "native.json"
    report = build / "native-errors.json"
    old = json.loads(state.read_text()) if state.is_file() else {}

    version = frontend_key(tools)
    tasks = list(tasks)
    records = {str(t.obj.relative_to(build)): (t, {}) for t in tasks}
    if len(tasks) != len(records):
        raise ValueError("duplicate native output")

    declarations = {}

    def inputs(task, collect=None):
        return job_key(version, task.sources, task.links, collect)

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
        retain_backend(row, before)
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
        if (inputs(task, declarations) != row["source"] or digest(task.output) != row["ir"]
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
        # The doc generator needs a subset of the graph. Keep verified
        # core entries from a previous partial import until the full pass.
        current = old.copy() if partial else {}
        current.update({n: r for n, (_, r) in records.items()})
        save(state, json.dumps(current, indent=2).encode())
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
    verify_array_links(tasks, declarations)
    if frontend_key(tools) != version or toolchain(env) != backend:
        raise ValueError("native compiler changed during build")
    return backend, {name: row["object"] for name, (_, row) in records.items()}


def bootstrap_links(build, flags, verified, *, members=None):
    """With flags=None only the final archive is needed. DOC already exists."""
    backend, digests = verified
    all_members = objects(build / "gnu")
    if members is None:
        members = all_members
        archive = build / "libgnu.a"
    else:
        wanted = set(members)
        if members != [n for n in all_members if n in wanted]:
            raise ValueError("Invalid bootstrap archive selection")
        archive = build / "libgnu-bootstrap.a"
    doc = build / "make-docfile" if flags is not None else None
    receipt = build / ("bootstrap-links.json" if doc else "archive.json")
    env = backend_environment()
    tools = []
    for program in (("ar", "ld") if doc else ("ar",)):
        binary = Path(shutil.which(program) or program).resolve(strict=True)
        tools.append((str(binary), digest(binary)))
    inputs = key([backend, tools, env, flags, archive.name, digests["helpers/make-docfile.o"] if doc else None,
                  [(name, digests["gnu/" + name]) for name in members]])
    old = json.loads(receipt.read_text()) if receipt.is_file() else {}
    outputs = ([archive] if members else []) + ([doc] if doc else [])
    if (old.get("inputs") == inputs and (not doc or os.access(doc, os.X_OK))
            and all(path.is_file() and not path.is_symlink() and digest(path) == old.get(path.name)
                    for path in outputs)):
        return archive, doc
    # Always start from an empty archive. Updating in place with ar rcs
    # would keep stale members after a manifest change.
    with tempfile.TemporaryDirectory(dir=build) as tmp:
        lib = Path(tmp) / archive.name
        if members:
            subprocess.run(["ar", "rcs", lib, *members], cwd=build / "gnu", env=env, check=True)
        if doc:
            tool = Path(tmp) / doc.name
            subprocess.run(["clang", "-arch", "arm64", build / "helpers/make-docfile.o",
                            *([lib] if members else []), *flags, "-o", tool], env=env, check=True)
        if members:
            lib.replace(archive)
        if doc:
            tool.replace(doc)
    save(receipt, json.dumps({"inputs": inputs, **{p.name: digest(p) for p in outputs}}, sort_keys=True).encode())
    return archive, doc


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
