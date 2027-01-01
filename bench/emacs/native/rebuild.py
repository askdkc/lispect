"""Rebuild the native editor in a fresh directory, reusing a trusted Emacs 31.1.90 Lisp cache."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[3]
PORT = ROOT / "ports/emacs-31.1.90"
NATIVE = runpy.run_path(str(ROOT / "tools/native-unit.py"))
PRELOAD = runpy.run_path(str(ROOT / "tools/emacs-preloads.py"))
LIBRARIES = (PORT / "libraries").read_text().splitlines()


def run(*cmd, **kwargs):
    subprocess.run(cmd, check=True, **kwargs)


def digest(file):
    return sha256(file.read_bytes()).hexdigest()


def reuse_or_build(out, previous, index, obj, key, command, data):
    name = str(obj.relative_to(out))
    cached = index.get(name)
    if (cached and cached["key"] == key and (previous / name).is_file()
            and digest(previous / name) == cached["object"]):
        run("/bin/cp", "-c", previous / name, obj)
    else:
        run(*command, input=data, cwd=ROOT, env={"PATH": "/nonexistent"})
    return dict(key=key, object=digest(obj))


def drivers(out, llvm, previous=None, index=None):
    host = ROOT / "target/arm64/lispect"
    compiler = digest(host)
    result = {}
    for tool in ("unit", "object", "core", "link"):
        if not llvm or tool != "link":
            source = subprocess.check_output([host, "run", "tools/emacs-prepare.lisp", tool], cwd=ROOT)
            exe = out / "tools" / tool
            key = sha256(compiler.encode() + source).hexdigest()
            result[f"tools/{tool}"] = reuse_or_build(
                out, previous, index or {}, exe, key, [host, "build", "--arm64", "-", "-o", exe], source)
    return result


def llvm_object(code, obj):
    run(*NATIVE["llvm_object_command"](["-O3", "-Wno-override-module"]), "-", "-o", obj, input=code)


def modules(out, jobs, llvm, packed=False, reuse=None):
    """Use the same complete, digest-checked module set for both backends."""
    links = NATIVE["array_links"]((PORT / "core").glob("*.lisp"))
    if not llvm and reuse is None:
        reuse = DirectObjects(out, None)

    def compile_unit(row):
        path, _, expected = row.split()
        src = PORT / path
        data = src.read_bytes()
        if sha256(data).hexdigest() != expected:
            raise ValueError(f"changed native module: {path}")
        if src in links:
            data = NATIVE["bind_arrays"](data, links[src])
        if packed:
            data = PRELOAD["bind"](path, data)
        patch = [ROOT / "emacs/closure-dispatch.lisp"] if path == "core/eval.lisp" else []
        obj = (out / path).with_suffix(".o")
        if llvm:
            code = subprocess.check_output([out / "tools/unit", "-", *patch], input=data)
            llvm_object(code, obj)
        else:
            reuse.compile(obj, "--unit", data, *patch)
        return obj

    with ThreadPoolExecutor(jobs) as pool:
        objects = list(pool.map(compile_unit, (PORT / "units").read_text().splitlines()))
    if len(set(objects)) != 177:
        raise ValueError("incomplete native module set")
    return objects


class DirectObjects:
    """Reuse only objects with the same emitter and actual compiler inputs."""

    def __init__(self, out, previous, index=None):
        self.out = out
        self.emitter = out / "tools/object"
        self.compiler = digest(self.emitter)
        self.previous = previous
        self.old = index or {}
        self.index = {}

    def compile(self, obj, mode, data, *patch):
        key = sha256((self.compiler + mode + "".join(map(digest, patch))).encode() + data).hexdigest()
        name = str(obj.relative_to(self.out))
        self.index[name] = reuse_or_build(self.out, self.previous, self.old, obj, key,
                                          [self.emitter, mode, "-", obj, *patch], data)


def runtime(out, llvm, reuse=None):
    """Lower the five Lispect port objects as in tools/emacs-link.lisp."""
    core = out / "tools/core"
    emitter = out / "tools/object"
    if not llvm and reuse is None:
        reuse = DirectObjects(out, None)
    for name, op, src in (("core", "assembly", PORT / "core.lisp"),
                          ("lispect-posix", "posix-assembly", PORT / "posix.lisp"),
                          ("lispect-port", "emacs-base", "-")):
        asm = subprocess.check_output([core, op, src], input=b"")
        obj = out / "core" / (name + ".o")
        if llvm:
            run(emitter, "--asm", "-", obj, input=asm)
        else:
            reuse.compile(obj, "--asm", asm)
    for name, op, sources, abis in (
        ("primitives", "defun-ir", ["emacs/primitives.lisp", PORT / "primitives.lisp",
                                     "emacs/closure.lisp"], ["defun", "closure"]),
        ("sort", "sort-ir", ["emacs/timsort.lisp"], ["sort"]),
    ):
        data = b"\n".join((ROOT / src).read_bytes() for src in sources)
        body = subprocess.check_output([core, op, "-"], input=data)
        header = b"(native-module 1)\n"
        declarations = []
        for stem in abis:
            code = (ROOT / "emacs" / (stem + "-abi.lisp")).read_bytes()
            if not code.startswith(header):
                raise ValueError(f"bad ABI header: {stem}")
            declarations.append(code[len(header):])
        abi = header + b"\n".join(declarations)
        code = body + b"\n" + subprocess.check_output([out / "tools/unit", "-"], input=abi)
        obj = out / "core" / ("lispect-" + name + ".o")
        if llvm:
            llvm_object(code, obj)
        else:
            reuse.compile(obj, "--port", code)


def preloads(cache, out, jobs, reuse):
    image, source = PRELOAD["pack"](cache, jobs)
    packed = out / "core/preloads.o"
    packed.write_bytes(image)
    glue = out / "core/preload-abi.o"
    reuse.compile(glue, "--unit", (ROOT / "emacs/preload-abi.lisp").read_bytes())
    return [packed, glue], source


def link(out, objects, llvm):
    exe = out / "bin/temacs"
    core = [out / "core/core.o", *(obj for obj in objects if obj.parent.name == "core")]
    core.extend(out / "core" / ("lispect-" + name + ".o") for name in ("port", "posix", "primitives", "sort"))
    gnu = [obj for obj in objects if obj.parent.name == "gnu"]
    if not llvm:
        manifest = ["fingerprint", *(f"obj {p}" for p in core), *(f"gnu {p}" for p in gnu), *LIBRARIES]
        run(out / "tools/link", "-", exe, input="\n".join(manifest) + "\n", text=True)
        return
    # Use the pinned framework and library set with the Darwin linker.
    flags = []
    for row in LIBRARIES:
        lib = row.split(" ", 1)[1]
        if ".framework/" in lib:
            flags.extend(["-framework", Path(lib).name])
        elif lib.startswith("/usr/lib/"):
            if lib != "/usr/lib/libSystem.B.dylib":
                flags.append("-l" + Path(lib).name[3:].split(".")[0])
        else:
            flags.append(lib)
    archive = out / "libgnu.a"
    run("ar", "rcs", archive, *gnu)
    run("clang", "-arch", "arm64", "-o", exe, *core, archive, *flags)
    fingerprint = out / "tools/make-fingerprint"
    run("clang", "-arch", "arm64", "-o", fingerprint, out / "helpers/make-fingerprint.o", archive)
    run(fingerprint, "temacs", cwd=exe.parent)
    run("codesign", "--force", "--sign", "-", exe)


def publish_libraries(cache, out):
    """Install lazy bindings after loadup, following tools/emacs-resources.lisp."""
    lisp = out / "lisp"
    if lisp.is_symlink():
        raise ValueError("expected a private Lisp tree")
    with tempfile.TemporaryDirectory(dir=out) as stage:
        patches = Path(stage) / "patches"
        run("/bin/cp", "-cR", cache / "library-patches", patches)
        for name in (cache / "bytecode.txt").read_text().splitlines():
            path = Path(name)
            if path.is_absolute() or ".." in path.parts or path.suffix != ".el":
                raise ValueError(f"invalid library path: {name}")
            relative = path.with_suffix(".elc")
            dest = lisp / relative
            if not dest.is_file() or dest.resolve() != dest:
                raise ValueError(f"expected a private bytecode file: {relative}")
            patch = patches / relative
            if patch.is_file():
                patch.replace(dest)


def dump(cache, out):
    for path in ("etc", "native-lisp", "library-loader.el", "captured", "selected.sexp", "site-lisp"):
        (out / path).symlink_to((cache / path).resolve(strict=True))
    (out / "Frameworks/native-lisp").symlink_to(out / "native-lisp")
    # On APFS clone the precompiled tree. Only the temporary dump hook
    # needs a private write. The system cp falls back to a regular copy.
    run("/bin/cp", "-cR", cache / "lisp", out / "lisp")
    hook = out / "lisp/site-load.el"
    if hook.is_symlink() or hook.exists():
        raise ValueError("expected a completed cache without a pending dump hook")
    shutil.copyfile(cache / "site-load.el", hook)
    bin_dir = out / "bin"
    shutil.copy2(bin_dir / "temacs", bin_dir / "emacs")
    env = dict(PATH="/nonexistent", HOME=str(out), EMACSDATA=str(out / "etc"),
               EMACSDOC=str(out / "etc"), EMACSPATH=str(bin_dir), LC_ALL="C")
    with (out / "dump.log").open("w") as log:
        run(bin_dir / "temacs", "-batch", "-l", "loadup", "--temacs=pdump",
            "--bin-dest", str(bin_dir) + "/", "--eln-dest", str(out) + "/",
            cwd=bin_dir, env=env, stdout=log, stderr=subprocess.STDOUT, timeout=180)
    hook.unlink()
    publish_libraries(cache, out)
    run("codesign", "--verify", "--strict", bin_dir / "emacs")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--jobs", type=int, default=4)
    backend = parser.add_mutually_exclusive_group()
    backend.add_argument("--llvm", action="store_true", help="compile checked native IR with Clang -O3")
    backend.add_argument("--pack-preloads", action="store_true", help="link compiled preloads into the direct editor")
    parser.add_argument("--reuse", type=Path, help="trusted prior direct build with an object index")
    args = parser.parse_args()
    cache, out = args.cache.resolve(strict=True), args.output.resolve()
    if args.jobs < 1 or cache == out or cache in out.parents:
        parser.error("choose a fresh directory outside the source cache and a positive job count")
    if args.reuse and (args.llvm or not (args.reuse / "build.json").is_file()):
        parser.error("--reuse requires a previous direct build and the direct backend")
    previous = json.loads((args.reuse / "build.json").read_text()) if args.reuse else {}
    if args.reuse and not previous.get("objects"):
        parser.error("the specified build has no object index")
    for path in ("lisp", "site-load.el", "native-lisp", "captured", "library-patches", "bytecode.txt"):
        (cache / path).resolve(strict=True)
    out.mkdir(parents=True)
    for path in ("core", "gnu", "helpers", "tools", "bin", "Frameworks"):
        (out / path).mkdir()
    tools = drivers(out, args.llvm, args.reuse, previous.get("tools"))
    reuse = None if args.llvm else DirectObjects(out, args.reuse, previous.get("objects"))
    objects = modules(out, args.jobs, args.llvm, args.pack_preloads, reuse)
    runtime(out, args.llvm, reuse)
    extra, source = preloads(cache, out, args.jobs, reuse) if args.pack_preloads else ([], None)
    link(out, objects + extra, args.llvm)
    dump(cache, out)
    info = dict(backend="LLVM -O3" if args.llvm else "direct ARM64", units=len(objects),
                compiler=digest(ROOT / "target/arm64/lispect"), manifest=digest(PORT / "units"),
                executable=digest(out / "bin/emacs"), dump=digest(out / "bin/emacs.pdmp"),
                libraries=digest(cache / "captured"))
    if reuse:
        info.update(tools=tools, objects=reuse.index, packed_preloads=source)
    (out / "build.json").write_text(json.dumps(info, indent=2) + "\n")
    print(out / "bin/emacs")


if __name__ == "__main__":
    main()
