"""Export configured Lispect inputs and rebuild a Darwin Emacs without a C checkout."""
from collections import Counter, defaultdict
from contextlib import ExitStack
from functools import lru_cache
from concurrent.futures import ThreadPoolExecutor
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import shlex
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
BIN = Path(os.environ.get("LISPECT_EMACS_BIN", ROOT / "target/arm64"))
IMPORT = runpy.run_path(str(ROOT / "tools/native-unit.py"))
REBUILD = runpy.run_path(str(ROOT / "tools/emacs-rebuild.py"))
PLAN = runpy.run_path(str(ROOT / "tools/emacs-plan.py"))
isolated_environment = runpy.run_path(str(ROOT / "tools/emacs-install.py"))["isolated_environment"]
PROGRAMS = {
    "emacsclient": "bin", "etags": "bin", "ebrowse": "bin",
    "movemail": "libexec", "hexl": "libexec",
    "make-fingerprint": None, "make-docfile": None,
}
PORTS = ["lispect-port.o", "lispect-posix.o", "lispect-sort.o", "lispect-primitives.o"]
PORT_INPUTS = {"region-cache.c": "runtime/emacs.lisp", "sort.c": "runtime/timsort.lisp",
               "dynlib.c": "posix.lisp", "terminfo.c": "posix.lisp"}
FORMAT = "lispect-emacs-arm64-1"
NATIVE_FORMAT = "lispect-native-1"
NATIVE_HEADER = b"(native-module 1)\n"


RUNTIME_FORMAT = "lispect-emacs-runtime-1"
PORT_SOURCES = ("timsort", "sort-abi", "primitives", "defun-abi", "closure", "closure-abi", "closure-dispatch")
HEAP_SOURCES = ("alloc", "sort", "region-cache", "registry", "mark-stack")
HOOKS = ("library-forms", "library-packets", "library-capture", "library-loader",
         "preload", "preload-check", "site-start")


def bundle_runtime(kit):
    """Store all editable native ports and bootstrap programs as Lispect."""
    runtime = kit / "runtime"
    hooks = runtime / "hooks"
    hooks.mkdir(parents=True)
    for name in PORT_SOURCES:
        shutil.copyfile(ROOT / "emacs" / (name + ".lisp"), runtime / (name + ".lisp"))
    shutil.copyfile(ROOT / "compiler/emacs-memory.lisp", runtime / "memory.lisp")
    heap = b"\n".join((ROOT / "emacs" / (name + ".lisp")).read_bytes() for name in HEAP_SOURCES)
    REBUILD["save"](runtime / "emacs.lisp", heap)
    sources = [(ROOT / "emacs" / (name + ".el")).read_bytes() for name in HOOKS]
    modules = PLAN["translate_packets"](BIN / "lispect-emacs", "emit-lispect", sources)
    if len(modules) != len(HOOKS):
        raise ValueError("Incomplete runtime conversion")
    for name, program in zip(HOOKS, modules):
        REBUILD["save"](hooks / (name + ".lisp"), program)


def runtime_inputs(kit, config):
    runtime = kit / "runtime"
    if "runtime" not in config and not os.path.lexists(runtime):
        return None  # Previously exported kits use compiler-supplied ports.
    if config.get("runtime") != RUNTIME_FORMAT or runtime.is_symlink():
        raise ValueError("Unknown or redirected Lispect runtime")
    expected = {runtime / (n + ".lisp") for n in (*PORT_SOURCES, "memory", "emacs")}
    expected.update(runtime / "hooks" / (n + ".lisp") for n in HOOKS)
    if (runtime / "hooks").is_symlink() or set(runtime.rglob("*.lisp")) != expected:
        raise ValueError("Incomplete Lispect runtime")
    for file in expected:
        if file.is_symlink() or not file.is_file() or not file.stat().st_size:
            raise ValueError(f"Missing runtime source: {file}")
        if file.parent.name == "hooks":
            with file.open("rb") as stream:
                if stream.read(len(PLAN["HEADER"])) != PLAN["HEADER"]:
                    raise ValueError(f"Invalid runtime module: {file}")
    return runtime


def project_hooks(runtime, build):
    modules = [(runtime / "hooks" / (name + ".lisp")).read_bytes() for name in HOOKS]
    programs = PLAN["translate_packets"](BIN / "lispect-emacs", "project-elisp", modules)
    directory = build / "runtime"
    directory.mkdir()
    if len(programs) != len(HOOKS):
        raise ValueError("Incomplete runtime projection")
    for name, program in zip(HOOKS, programs):
        REBUILD["save"](directory / (name + ".el"), program)
    hashes = {name: [hashlib.sha256(module).hexdigest(), hashlib.sha256(program).hexdigest()]
              for name, module, program in zip(HOOKS, modules, programs)}
    PLAN["save"](build / "runtime.json", json.dumps(hashes, sort_keys=True))


def verify_hooks(runtime, build):
    hashes = json.loads((build / "runtime.json").read_text())
    for name in HOOKS:
        source = runtime / "hooks" / (name + ".lisp")
        output = build / "runtime" / (name + ".el")
        if output.is_symlink() or hashes.get(name) != [REBUILD["digest"](source), REBUILD["digest"](output)]:
            raise ValueError(f"Changed bootstrap program: {name}")


def hook_source(build, name):
    directory = build / "runtime"
    if directory.is_dir() or (build / "runtime.json").exists():
        return directory / name
    return ROOT / "emacs" / name


def run(*cmd, **opts):
    subprocess.run(cmd, check=True, **opts)


def configured_many(directory, expressions):
    # Expand all settings in one make process. lib/Makefile.in examines
    # $< in ALL_CFLAGS. A rule without a prerequisite enables -Demacs even
    # for the ordinary gnulib objects shared with standalone utilities.
    # GNU Make 3.81 restarts after generating src/lisp.mk. With -sf
    # Makefile -f - it reads Makefile twice and loses the stdin recipe.
    recipe = "include Makefile\n.PHONY: lp-export lp-input.c\nlp-export: lp-input.c\n"
    recipe += "".join(f"\t$(info lp-value-{i}={expr})\n" for i, expr in enumerate(expressions.values()))
    recipe += "\t@:\n"
    output = subprocess.check_output(
        ['make', '-s', '-f', '-', 'lp-export', 'DEPFLAGS='],
        text=True, input=recipe, cwd=directory)
    values = {}
    for line in output.splitlines():
        if not line.startswith("lp-value-"):
            continue
        prefix, sep, value = line.partition("=")
        if not sep or prefix in values:
            raise ValueError(f"Invalid Makefile response in {directory}")
        values[prefix] = shlex.split(value)
    if set(values) != {f"lp-value-{i}" for i in range(len(expressions))}:
        raise ValueError(f"Incomplete Makefile response in {directory}")
    return {key: values[f"lp-value-{i}"] for i, key in enumerate(expressions)}


def import_settings(tree):
    return {
        "gnu": configured_many(tree / "lib", {
            "objects": "$(libgnu_a_OBJECTS)", "flags": "$(CPPFLAGS) $(ALL_CFLAGS)"}),
        "helpers": configured_many(tree / "lib-src", {
            "bin": "$(INSTALLABLES)", "libexec": "$(UTILITIES)", "build_tools": "$(DONT_INSTALL)",
            "scripts": "$(SCRIPTS)",
            "flags": "$(CPP_CFLAGS)", "move": "$(MOVE_FLAGS)",
            "link": "$(LDFLAGS) $(LIBS_SYSTEM)", "etags": "$(LIBS_ETAGS)",
            "movemail": "$(LIBS_MOVE)",
            "emacsclient": "$(LIB_WSOCK32) $(EUIDACCESS_LIBGEN) $(FILE_HAS_ACL_LIB) $(LIBS_ECLIENT)"}),
        "core": configured_many(tree / "src", {
            "objects": "$(ALLOBJS)", "objc": "$(NS_OBJC_OBJ)",
            "flags": "$(CPPFLAGS) $(ALL_CFLAGS) $(PROFILING_CFLAGS)",
            "objc_flags": "$(CPPFLAGS) $(ALL_OBJC_CFLAGS) $(PROFILING_CFLAGS)",
            "docs": "$(doc_obj)", "machine": "$(SOME_MACHINE_OBJECTS)",
            "link": "$(TEMACS_LDFLAGS) $(LDFLAGS) $(LIBES)"})}


def helper_links(settings):
    return {prog: settings["link"] + settings.get(prog, []) for prog in PROGRAMS}


def unit_input(group, obj, settings):
    path = Path(obj)
    if path.is_absolute() or ".." in path.parts or path.suffix != ".o":
        raise ValueError(f"Unexpected {group} build input: {obj}")
    if group == "core" and obj in settings["objc"]:
        return path.with_suffix(".m"), settings["objc_flags"]
    flags = settings["flags"]
    if group == "gnu" and obj.startswith("e-"):
        return Path(obj[2:]).with_suffix(".c"), [*flags, "-Demacs"]
    if group == "helpers" and obj in ("pop.o", "movemail.o"):
        flags = flags + settings["move"]
    return path.with_suffix(".c"), flags


def native_inventory(tree, settings):
    """Keep the configured selection independent of exported objects.txt."""
    core = settings["core"]
    replaced = {Path(name).with_suffix(".o").name for name in PORT_INPUTS}
    missing = replaced.difference(core["objects"])
    if missing:
        raise ValueError(f"Unexpected Darwin port selection, missing {sorted(missing)}")
    if not set(core["objc"]) <= set(core["objects"]) - replaced:
        raise ValueError("Unexpected Objective-C object selection")
    helpers = settings["helpers"]
    for field, folder in (("bin", "bin"), ("libexec", "libexec"), ("build_tools", None), ("scripts", "scripts")):
        expected = ["rcs2log"] if field == "scripts" else [p for p, dest in PROGRAMS.items() if dest == folder]
        actual = helpers[field]
        if sorted(actual) != sorted(expected):
            raise ValueError(f"Configured lib-src {field} differs from bundle: {actual}, expected {expected}")
    objects = {"core": [name for name in core["objects"] if name not in replaced],
               "gnu": settings["gnu"]["objects"],
               "helpers": [name + ".o" for name in (*PROGRAMS, "pop")]}
    result = {"ports": dict(PORT_INPUTS)}
    for group, directory in (("core", "src"), ("gnu", "lib"), ("helpers", "lib-src")):
        pairs = []
        seen = set()
        for obj in objects[group]:
            filename, _ = unit_input(group, obj, settings[group])
            name = Path(obj).name
            if group == "core" and name != obj:
                raise ValueError(f"Unexpected core object path: {obj}")
            if name in seen:
                raise ValueError(f"Duplicate configured output: {group}/{name}")
            seen.add(name)
            if not (tree / directory / filename).is_file():
                raise ValueError(f"Missing configured source: {directory}/{filename}")
            pairs.append([name, str(filename)])
        result[group] = pairs
    return result


def source_names(config, group, names):
    if "native_sources" not in config:
        return {}  # Older kits only carry the link order.
    inventory = config["native_sources"]
    if (not isinstance(inventory, dict) or set(inventory) != {"core", "gnu", "helpers", "ports"}
            or inventory.get("ports") != PORT_INPUTS or config.get("native") != NATIVE_FORMAT):
        raise ValueError("Invalid configured native source inventory")
    rows = inventory[group]
    if (not isinstance(rows, list) or any(not isinstance(pair, list) or len(pair) != 2
            or not all(isinstance(x, str) for x in pair) for pair in rows)
            or [row[0] for row in rows] != names):
        raise ValueError(f"Configured {group} sources disagree with objects.txt")
    for obj, filename in rows:
        path = Path(filename)
        stem = obj[2:-2] if group == "gnu" and obj.startswith("e-") else obj[:-2]
        if (path.is_absolute() or ".." in path.parts or str(path) != filename or path.stem != stem
                or path.suffix not in ((".c", ".m") if group == "core" else (".c",))
                or (group == "core" and filename in PORT_INPUTS)):
            raise ValueError(f"Invalid configured source for {group}/{obj}: {filename}")
    return dict(rows)


def check_native_header(stream, path, original=None):
    if stream.read(len(NATIVE_HEADER)) != NATIVE_HEADER:
        raise ValueError(f"Missing native module header: {path}")
    if original is None:
        return
    expected = f'(source-file "{original}")'.encode()
    for line in stream:
        if line.startswith(b"(source-file ") and line.strip() == expected:
            return
        if line.startswith((b"(source-file ", b"(native ", b"(global ", b"(extern ")):
            break
    raise ValueError(f"Wrong native source for {path}, expected {original}")


def write_names(dest, names):
    (dest / "objects.txt").write_text("".join(n + "\n" for n in names))
    REBUILD["objects"](dest)


def bundle_header(header):
    # Check the paths used by ns_relocate before compiling any units.
    # The bootstrap dump runs from build/core, outside the final .app.
    required = {"PATH_LOADSEARCH": "Contents/Resources/lisp",
                "PATH_REL_LOADSEARCH": "Contents/Resources/lisp",
                "PATH_SITELOADSEARCH": "Contents/Resources/site-lisp",
                "PATH_DATA": "Contents/Resources/etc", "PATH_DOC": "Contents/Resources/etc",
                "PATH_EXEC": "Contents/MacOS/libexec", "PATH_INFO": "Contents/Resources/info"}
    for key, expected in required.items():
        paths = re.findall(rf'^#define {key} "([^"\n]*)"$', header, re.M)
        if paths != [expected]:
            raise ValueError(f"Expected a self-contained Emacs app, invalid {key}: {paths}")
    result, count = re.subn(r'^#define PATH_DUMPLOADSEARCH ".*"$',
                            '#define PATH_DUMPLOADSEARCH "../lisp"', header, flags=re.M)
    if count != 1:
        raise ValueError("Missing or duplicate dump search path")
    return result


def check_load_path(tree, source, ir):
    if os.fsencode(tree / "lisp") in ir:
        raise ValueError(f"unrelocated load path in {source}")


def export(work, kit, jobs):
    tree = work / "src"
    source = tree / "src"
    resources = work / "Lispect.app/Contents"
    core = kit / "core"
    names = REBUILD['objects'](work / "units")
    settings = import_settings(tree)
    if settings["core"]["objects"] != names + PORTS:
        raise ValueError("unexpected link inputs")
    if work in kit.parents or kit in work.parents:
        raise ValueError("use separate build and kit directories")
    kit.mkdir(parents=True, exist_ok=False)
    core.mkdir()
    write_names(core, names)
    relocating = {"comp.o", "callproc.o", "lread.o"}
    for name in names:
        if name not in relocating:
            shutil.copy2(work / "units" / Path(name).with_suffix(".lisp"), core)
    for name in ("primitives", "posix", "core"):
        shutil.copy2(work / "generated" / (name + ".lisp"), kit)
    shell = kit / "Contents"
    lisp = resources / "Resources/lisp"
    bytecode = sorted(str(p.relative_to(lisp).with_suffix(".el")) for p in lisp.rglob("*.elc"))
    (kit / "bytecode.txt").write_text("".join(name + "\n" for name in bytecode))
    shutil.copytree(resources / "Resources", shell / "Resources",
                    ignore=shutil.ignore_patterns("*.elc", "*.eln", "*.pdmp"))
    for name in ("Info.plist", "PkgInfo", "MacOS/libexec/rcs2log"):
        (shell / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(resources / name, shell / name)

    lib = tree / "lib"
    helpers = tree / "lib-src"
    members = settings["gnu"]["objects"]
    # ar stores each member under its basename, including malloc/*.o.
    groups = [
        (lib, "gnu", members),
        (helpers, "helpers", [n + ".o" for n in [*PROGRAMS, "pop"]]),
        (source, "core", sorted(relocating)),
    ]
    with tempfile.TemporaryDirectory(dir=kit) as tmp:
        temp = Path(tmp)
        # The dump loader ignores EMACSLOADPATH. Resolve the staging lisp
        # directory relative to the dump process instead of the old tree.
        header = bundle_header((source / "epaths.h").read_text())
        (temp / "epaths.h").write_text(header)
        tasks = []
        for directory, group, objects in groups:
            if group != "core":
                (kit / group).mkdir()
                write_names(kit / group, [Path(n).name for n in objects])
            for obj in objects:
                path, flags = unit_input(group, obj, settings[group])
                tasks.append((directory, group, path, flags, Path(obj).stem))

        tasks.sort(key=lambda task: (task[0] / task[2]).stat().st_size, reverse=True)
        with ThreadPoolExecutor(max_workers=jobs) as pool:
            list(pool.map(lambda task: export_unit(tree, kit, temp, task), tasks))

    flags = settings["core"]["link"]
    (kit / "kit.json").write_text(json.dumps({"format": FORMAT, "link": flags, "helper_links": helper_links(settings["helpers"])}, indent=2) + "\n")
    print(f"Exported {len(names)} core and {len(members)} library units plus {len(PROGRAMS)+1} helper units")


def export_unit(tree, kit, temp, task):
    # Export from a comparison build. Keep both IR streams in memory, and
    # scope every output by group even if two source stems coincide.
    directory, group, path, flags, stem = task
    extra = ["-I" + str(temp)] if group == "core" else []
    ir = subprocess.check_output(["clang", "-std=gnu23", *extra, *flags, "-g0", "-S", "-emit-llvm",
                                  "-fno-discard-value-names", path, "-o", "-"], cwd=directory)
    if group == "core":
        check_load_path(tree, path, ir)
    program, effects, _ = IMPORT["import_native"](BIN / "lispect-unit", ir, Path(stem + ".ll"))
    REBUILD["save"](kit / group / (stem + ".lisp"), program)
    REBUILD["save"](kit / group / (stem + ".tsv"), effects.encode())


def abi_source(paths):
    parts = [p.read_bytes() for p in paths]
    versioned = [part.startswith(NATIVE_HEADER) for part in parts]
    if any(versioned):
        if not all(versioned):
            raise ValueError("Mixed native ABI module formats")
        return NATIVE_HEADER + b"\n".join(part[len(NATIVE_HEADER):] for part in parts)
    return b"\n".join(parts)  # Legacy runtime projects.


def port_jobs(kit, work, runtime=None):
    tool = BIN / "lispect-core"
    job = REBUILD["Job"]
    for name, op, out in [("core", "assembly", "core"), ("posix", "posix-assembly", "lispect-posix"),
                          (None, "emacs-base", "lispect-port")]:
        inputs = [kit / (name + ".lisp")] if name else []
        cmd = [tool, op, inputs[0] if inputs else "-"]
        if runtime is not None:
            cmd.append(runtime)
            inputs.append(runtime / "memory.lisp")
            if op != "assembly":
                inputs.append(runtime / "emacs.lisp")
        yield job(work / (out + ".o"), work / (out + ".s"), inputs,
                  lambda cmd=cmd: subprocess.check_output(cmd, stderr=subprocess.PIPE),
                  ["as", "-arch", "arm64"])
    emacs = runtime or ROOT / "emacs"
    for op, sources, leaves, obj in [
            ("sort-ir", [emacs / "timsort.lisp"], ["sort"], "lispect-sort"),
            ("defun-ir", [emacs / "primitives.lisp", kit / "primitives.lisp", emacs / "closure.lisp"],
             ["defun", "closure"], "lispect-primitives")]:
        abi = [emacs / (leaf + "-abi.lisp") for leaf in leaves]

        def lower(op=op, sources=sources, abi=abi):
            data = b"\n".join(p.read_bytes() for p in sources)
            body = subprocess.check_output([tool, op, "-"], input=data, stderr=subprocess.PIPE)
            # Lower leaves together so the module has one bounds runtime.
            return body + subprocess.check_output([BIN / "lispect-unit", "-"],
                                                  input=abi_source(abi), stderr=subprocess.PIPE)

        yield job(work / (obj + ".o"), work / (obj + ".ll"), sources + abi, lower,
                  ["clang", "-arch", "arm64", "-O3", "-Wno-override-module", "-Xclang",
                   "-llvm-verify-each", "-x", "ir", "-c"])


def link(build, helpers, flags, helper_flags, jobs, verified):
    core = build / "core"
    archive, _ = REBUILD["bootstrap_links"](build, None, verified)
    # A source-only bootstrap needs the same executable before the Lisp
    # and manual generators can run. Do not relink it at bundle time.
    names = REBUILD["objects"](core)
    outputs = [core / "temacs", build / "link.map", build / "make-fingerprint"]
    receipt = build / "temacs.json"
    key = REBUILD["key"]([verified, names, PORTS, flags, helper_flags.get("make-fingerprint", []),
                          REBUILD["digest"](archive)])
    saved = json.loads(receipt.read_text()) if receipt.is_file() else {}
    reuse = (saved.get("key") == key and all(not p.is_symlink() and p.is_file()
             and REBUILD["digest"](p) == saved.get(p.name) for p in outputs)
             and os.access(outputs[0], os.X_OK) and os.access(outputs[2], os.X_OK))

    def link_helper(prog):
        folder = helpers if PROGRAMS[prog] else build
        objs = [prog + '.o'] + (['pop.o'] if prog == 'movemail' else [])
        run('clang', '-arch', 'arm64', *objs, archive, *helper_flags.get(prog, []), '-o', folder / prog, cwd=build / 'helpers')

    programs = [name for name, folder in PROGRAMS.items() if folder and helpers is not None]
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        if not reuse:
            main = pool.submit(run, "clang", "-arch", "arm64", "-O2", "-o", "temacs", "core.o",
                               *names, *PORTS, archive, *flags, "-Wl,-map,../link.map", cwd=core)
            programs.append("make-fingerprint")
        list(pool.map(link_helper, programs))
        if not reuse:
            main.result()
    if reuse:
        print("Reusing verified temacs link", flush=True)
    else:
        run(build / 'make-fingerprint', 'temacs', cwd=core)
        run('codesign', '--force', '--sign', '-', 'temacs', cwd=core)
        REBUILD["save"](receipt, json.dumps({"key": key, **{p.name: REBUILD["digest"](p)
                                                           for p in outputs}}, sort_keys=True).encode())


def byte_compile(kit, dest, jobs, env, progress):
    build = dest / "build"
    lisp = build / "lisp"
    boot = build / "core/bootstrap-emacs"
    if not progress.get("boot"):
        shutil.copy2(build / "core/temacs", boot)
        with (build / "bootstrap.log").open("wb") as log:
            run("./temacs", "-batch", "-l", "loadup", "--temacs=pbootstrap",
                "--bin-dest", str(boot.parent) + "/", "--eln-dest", str(build) + "/",
                cwd=boot.parent, stdout=log, stderr=subprocess.STDOUT, env=env)
        dump_file = boot.with_suffix(".pdmp")
        if dump_file.is_symlink() or not dump_file.is_file() or not dump_file.stat().st_size:
            raise ValueError("Missing bootstrap dump")
        progress["boot"] = True
    if (build / "lispect-elisp").is_dir():
        env = dict(env, LISPECT_INITIALIZERS="1")
    files = (kit / "bytecode.txt").read_text().splitlines()
    for name in files:
        path = Path(name)
        if (path.is_absolute() or '..' in path.parts or path.suffix != ".el"
                or not (lisp / path).is_file()):
            raise ValueError(f"invalid byte compiler input: {name}")
    first = [f"emacs-lisp/{n}.el" for n in ("macroexp", "cconv", "byte-opt", "bytecomp")]
    rest = [name for name in files if name not in first]
    logs = build / "byte-compile"
    logs.mkdir(exist_ok=True)
    sites = build / "sites"
    sites.mkdir(exist_ok=True)
    # Match the bootstrap dependency order. Use clean processes for
    # batches so that file-local changes do not leak across the tree.
    def batch(task, bootstrap=False):
        index, names = task
        label = f"{index:04}"
        logfile = logs / (label + (".bootstrap.log" if bootstrap else ".log"))
        # Use the same instruction format on both sides of the replay
        # check. During the first pass no definition collectors are active.
        if bootstrap:
            capture = ["-l", hook_source(build, "library-packets.el")] if "LISPECT_INITIALIZERS" in env else []
        else:
            capture = ["-l", hook_source(build, "library-capture.el")]
        replay = not bootstrap and index < len(first)
        if replay:
            # The compiler cannot advise itself during the initial bootstrap.
            # Record its expansions in a separate file once all four dependencies
            # are available. Keep the original bytecode authoritative.
            output = logs / (label + ".elc")
            capture += ["--eval", "(setq byte-compile-dest-file-function "
                        '(lambda (_) (getenv "LISPECT_REPLAY")))']

        with logfile.open("wb") as log:
            run(boot, "-Q", "--batch", "--eval",
                "(setq native-comp-jit-compilation nil max-lisp-eval-depth 4200 org--inhibit-version-check t)",
                *capture, "-f", "batch-byte-compile", *(lisp / n for n in names), cwd=lisp,
                stdout=log, stderr=subprocess.STDOUT,
                env=dict(env, EMACSLOADPATH=str(lisp), LISPECT_TREE=str(lisp),
                         LISPECT_REPLAY=str(output) if replay else "", LISPECT_PRELOAD_RANGES="1",
                         LISPECT_SITES=str(sites / f"{label}.tsv")))
        if replay and output.read_bytes() != (lisp / (names[0] + "c")).read_bytes():
            raise ValueError(f"bootstrap replay differs for {names[0]}")
        expected = [output] if replay else [lisp / (name + "c") for name in names]
        if any(p.is_symlink() or not p.is_file() or not p.stat().st_size for p in expected):
            raise ValueError(f"Missing bytecode in batch {label}")
        if not bootstrap:
            site = sites / f"{label}.tsv"
            if not site.is_file() or ("LISPECT_INITIALIZERS" in env and not site.with_suffix(".tsv.init").is_file()):
                raise ValueError(f"Missing capture records in batch {label}")

    def discard_batch(index, names, bootstrap=False):
        # Never let a later retry load a failed batch's partial output.
        # The first four replay batches own only their private copies.
        label = f"{index:04}"
        targets = ([logs / (label + ".elc")] if not bootstrap and index < len(first)
                   else [lisp / (name + "c") for name in names])
        if not bootstrap:
            targets.extend(sites / (label + ext) for ext in (".tsv", ".tsv.init"))
        for path in targets:
            path.unlink(missing_ok=True)

    for index, name in enumerate(first):
        if index >= progress.get("early", 0):
            try:
                batch((index, [name]), bootstrap=True)
            except (OSError, ValueError, subprocess.CalledProcessError):
                discard_batch(index, [name], bootstrap=True)
                raise
            progress["early"] = index + 1
    batches = [[name] for name in first] + [rest[i:i+10] for i in range(0, len(rest), 10)]
    done = set(progress.get("done", []))
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        tasks = {i: pool.submit(batch, (i, names)) for i, names in enumerate(batches) if i not in done}
    # Workers have stopped. Collect the successful batches even when an
    # earlier one failed, and never checkpoint half a batch.
    errors = []
    for index, future in tasks.items():
        if future.exception() is None:
            done.add(index)
        else:
            discard_batch(index, batches[index])
            errors.append(f"{index:04}: {future.exception()}")
    progress["done"] = sorted(done)
    if errors:
        raise ValueError(f"Byte compilation failed, see {logs}: " + "\n".join(errors))
    # Keep one bootstrap copy. Only publish the final, patched files.
    PLAN["save"](build / "bytecode.txt", "".join(name + "\n" for name in files))
    print(f"Bootstrapped {len(files)} Elisp bytecode files", flush=True)


def extract(build, mode):
    return subprocess.check_output([BIN / "lispect-emacs", mode, build])


def capture_sites(build, *, providers=None, provider_tree=None, ranges=None):
    grouped = {}
    copies = []
    requests = defaultdict(dict)
    for batch in sorted((build / "sites").glob("*.tsv")):
        for line in batch.read_text().split("\n"):
            if not line:
                continue
            name, sym, start, size, digest, signature, form = line.split("\t", 6)
            path = Path(name)
            if path.is_absolute() or ".." in path.parts or path.suffix != ".el":
                raise ValueError(f"invalid library path {name}")
            record = (int(start), int(size), digest, sym, signature, form)
            if ranges is not None:
                ranges.setdefault(name, []).append(record)
            if form == "nil":
                continue
            if form.startswith("@copy "):
                _, provider_digest, source = form.split(" ", 2)
                if source == name:
                    raise ValueError(f"Self-referential provider for {name} {sym}")
                key = (provider_digest, sym, signature)
                requests[source][key] = None
                copies.append((name, record, source, key))
            else:
                grouped.setdefault(name, []).append(record)
    # Resolve only direct copies after every parallel batch has finished.
    # A partial audit can use providers from the original bootstrap tree.
    # Index only requested definitions. A provider may supply many aliases
    # across batches, but its bytecode needs to be read only once.
    for source, requested in requests.items():
        if source in grouped:
            rows = grouped[source]
            tree = build / "lisp"
        else:
            rows = (providers or {}).get(source, [])
            tree = provider_tree
        for row in rows:
            key = row[2:5]
            if key in requested:
                if requested[key] is not None:
                    raise ValueError(f"Ambiguous provider for {row[3]} from {source}")
                requested[key] = row
        if tree is None or None in requested.values():
            raise ValueError(f"Missing provider for copied definitions from {source}")
        raw = (tree / (source + "c")).read_bytes()
        for key, row in requested.items():
            requested[key] = verified_site(raw, source, row)
    # Publish only after all direct providers have passed verification.
    for name, record, source, key in copies:
        grouped.setdefault(name, []).append((*record[:-1], requests[source][key]))
    return grouped


def preload_candidates(build, captures, *, publish=True):
    candidates = []
    for name, records in sorted(captures.items()):
        counts = Counter(row[3] for row in records)
        candidates.extend((name, row) for row in records if counts[row[3]] == 1)
    if publish:
        with (build / "candidates.tsv").open("w") as out:
            for index, (name, row) in enumerate(candidates):
                out.write(f"{index}\t{name}\t{row[3]}\t{row[4]}\n")
    return candidates


def verified_site(data, name, record):
    start, size, digest, sym, signature, form = record
    macro = form.startswith("(defmacro ")
    if macro != signature.endswith(" macro)") or not form.startswith(
            f"({'defmacro' if macro else 'defun'} {sym} "):
        raise ValueError(f"definition kind mismatch for {name} {sym}")
    prefix = "'(macro . #[" if macro else "#["
    raw = data[start:start+size]
    if (not raw.startswith(f"\n(defalias '{sym} {prefix}".encode())
            or hashlib.sha256(raw).hexdigest() != digest):
        raise ValueError(f"definition mismatch for {name} {sym} at {start}")
    return form


def inline_optimizers(data):
    return set(re.findall(
        rb"\[function-put ([^ ]+) [^]\n]*put byte-optimizer byte-compile-inline-expand(?= |\])",
        data))


def inline_lookup(build):
    # Scope indexes to this capture pass. Keep symbol names for source
    # declarations, but bound the number of bytecode buffers held for hashes.
    @lru_cache(maxsize=None)
    def declarations(name):
        source = (build / "lisp" / name).read_bytes()
        return set(re.findall(rb"^\(defsubst\s+(\S+)(?=\s)", source, re.M))

    @lru_cache(maxsize=8)
    def bytecode(name):
        data = (build / "lisp" / (name + "c")).read_bytes()
        return data, inline_optimizers(data)

    def lookup(name, record):
        symbol = record[3].encode()
        if symbol not in declarations(name):
            return None
        data, optimizers = bytecode(name)
        if symbol not in optimizers:
            return None
        return verified_site(data, name, record)

    return lookup


def inline_providers(grouped):
    providers = defaultdict(list)
    for name, records in grouped.items():
        providers[name.rsplit("/", 1)[-1][:-3].encode()].append((name, records))
    return providers


def inline_imports(build, name):
    source = (build / "lisp" / name).read_bytes()
    if b"(eval-when-compile" not in source:
        return set()
    return set(re.findall(rb"^\(eval-when-compile\s+\(require\s+'([\w-]+)\)\)", source, re.M))


def library_inlines(lookup, providers, name, forms, data, imports):
    # Only resolve explicit compile-time imports. If the symbol survives
    # anywhere in the bytecode, preserve the ordinary runtime lookup.
    if not imports:
        return []
    calls = set(re.findall(r"\(([^()\s]+)", "\n".join(forms)))
    helpers = {}
    candidates = (pair for feature in imports for pair in providers.get(feature, ()))
    for provider, records in candidates:
        if provider == name:
            continue
        for record in records:
            sym = record[3]
            if sym not in calls or sym.encode() in data:
                continue
            form = lookup(provider, record)
            if not form:
                continue
            if sym in helpers:
                raise ValueError(f"ambiguous inline {sym} in {name}")
            helpers[sym] = form
    return [helpers[sym] for sym in sorted(helpers)]


def preload_inlines(build, candidates, definitions):
    lookup = inline_lookup(build)
    calls = set(re.findall(r"\(([^()\s]+)", "\n".join(definitions)))
    helpers = {}
    for index in (build / "unbound.txt").read_text().splitlines():
        name, record = candidates[int(index)]
        sym = record[3]
        if sym not in calls:
            continue
        form = lookup(name, record)
        if not form:
            continue
        if sym in helpers:
            raise ValueError(f"ambiguous preload inline {sym}")
        helpers[sym] = form
    path = build / "inline.el"
    path.write_text("".join(helpers[sym] + "\n" for sym in sorted(helpers)))
    return path


def append_captured(build, candidates, definitions):
    # preload-check emits matches in candidate order, grouped by library.
    # Keep one bytecode buffer alive and defer publication until all rows
    # and the corresponding native units are ready.
    selected = [(build / "selected.sexp").read_text()]
    previous, owner = -1, None
    for line in (build / "captured.tsv").read_text().split("\n"):
        if not line:
            continue
        index, row = line.split("\t", 1)
        index = int(index)
        if not previous < index < len(candidates):
            raise ValueError("Unordered or invalid captured preload index")
        previous = index
        name, record = candidates[index]
        if name != owner:
            data = (build / "lisp" / (name + "c")).read_bytes()
            owner = name
        definitions.append(verified_site(data, name, record))
        selected.append(row + "\n")
    return "".join(selected)


def prepare_runtime(build, env):
    """Compile the loader through the same verified capture pipeline."""
    source = build / "library-loader.el"
    shutil.copy2(hook_source(build, "library-loader.el"), source)
    with tempfile.TemporaryDirectory(dir=build) as tmp:
        work = Path(tmp)
        sites = work / "sites"
        sites.mkdir()
        copy = work / source.name
        shutil.copy2(source, copy)
        run(build / "core/bootstrap-emacs", "-Q", "--batch", "--eval",
            "(setq native-comp-jit-compilation nil)", "-l", hook_source(build, "library-capture.el"),
            "-f", "batch-byte-compile", copy, cwd=work,
            env=dict(env, EMACSLOADPATH=str(build / "lisp"), LISPECT_TREE=str(work),
                     LISPECT_SITES=str(sites / "runtime.tsv")))
        rows = capture_sites(work).get(source.name, [])
        expected = PLAN["runtime_names"](build)
        if [row[3] for row in rows] != expected:
            raise ValueError("Incomplete Lispect loader capture")
        raw = copy.with_suffix(".elc").read_bytes()
        forms = [verified_site(raw, source.name, row) for row in rows]
        PLAN["save"](build / "lispect-runtime.el",
                     ";;; -*- lexical-binding: t; -*-\n" + "\n".join(forms) + "\n")


def write_site_load(build, path, units):
    with (build / "site-load.el").open("x") as out:
        out.write(";;; -*- lexical-binding: t; -*-\n(let ((load-history load-history))\n")
        out.write('  (load (expand-file-name "../library-loader.el") nil t t)\n')
        # The bootstrap collector registers the runtime's first nested
        # lambdas. Use a separate negative ID so preload keys stay stable.
        out.write('  (let ((lispect--loading (list -1000000)))\n'
                  f'    (load (expand-file-name "../{path}/lispect-runtime.eln") nil nil t))\n')
        out.write("  (lispect--remember-inlines)\n")
        for index, rel in enumerate(units, 1):
            out.write(f'  (let ((lispect--loading (list -{index})))\n'
                      f'    (load (expand-file-name "../{rel}") nil nil t))\n')
        out.write("""  (lispect--bind-inlines)
  (let (entries)
    (with-temp-buffer
      (insert-file-contents "../selected.sexp")
      (while (not (eobp))
        (let* ((row (read (current-buffer)))
               (name (car row))
               (binding (symbol-function name))
               (macro (eq (nth 3 (nth 2 row)) 'macro))
               (fn (if macro (cdr-safe binding) binding)))
          (unless (and (native-comp-function-p fn)
                       (or (not macro) (eq (car-safe binding) 'macro)))
            (error "Invalid native preload %S" name))
          (push (if macro (cons 'macro fn) fn) entries))
        (forward-line 1)))
    (setq lispect--preload-bindings (vconcat (nreverse entries)))))
""")


def select_preloads(build, boot, env):
    hook = build / "lisp/site-load.el"
    with ExitStack() as cleanup:
        with hook.open("xb") as out:
            cleanup.callback(hook.unlink)
            out.write(hook_source(build, "preload-check.el").read_bytes())
            out.write(b"\n(lispect-select-preloads)\n")
        with (build / "selection.log").open("wb") as log:
            run("./temacs", "-batch", "-l", "loadup", "--temacs=pdump",
                "--bin-dest", str(boot.parent) + "/", "--eln-dest", str(build) + "/",
                cwd=boot.parent, stdout=log, stderr=subprocess.STDOUT, env=env)


def prepare_preloads(build, env, captures, progress):
    # The capture receipt verifies the full tree before any stage is reused.
    boot = build / "core/bootstrap-emacs"
    version = progress.get("preload_scan")
    if not version:
        # preload.el consumes the build path from command-line-args-left.
        # Report the ABI directory in that same bootstrap process.
        output = subprocess.check_output(
            [boot, "-Q", "--batch", "-l", hook_source(build, "preload.el"), build,
             "--eval", '(princ (concat "\\nLISPECT-ABI=" comp-native-version-dir "\\n"))'],
            text=True, env=dict(env, EMACSLOADPATH=str(build / "lisp")))
        matches = re.findall(r"^LISPECT-ABI=([0-9_]+-[0-9a-f]+)$", output, re.M)
        if len(matches) != 1:
            raise ValueError("Missing or ambiguous native version in preload scan")
        version = progress["preload_scan"] = matches[0]
    path = Path("native-lisp", version, "preloaded")
    if "preload_units" not in progress:
        selected = progress.get("preload_selected", False)
        candidates = preload_candidates(build, captures, publish=not selected)
        if not selected:
            # Match against the final bytecode startup, not the interpreter
            # that loaded extra libraries for macro expansion.
            select_preloads(build, boot, env)
            progress["preload_selected"] = True
        definitions = extract(build, "extract-preloads").decode().removesuffix("\n").split("\n")
        selection = append_captured(build, candidates, definitions)
        if len(definitions) != len(selection.splitlines()):
            raise ValueError("preload selection count mismatch")
        preload_inlines(build, candidates, definitions)
        for start in range(0, len(definitions), 100):
            source = build / f"lispect-preload-{start//100:03d}.el"
            PLAN["save"](source, ";;; -*- lexical-binding: t; -*-\n" + "\n".join(definitions[start:start+100]) + "\n")
        PLAN["save"](build / "selected.sexp", selection)
        progress["preload_units"] = len(definitions)
    if not progress.get("preload_runtime"):
        prepare_runtime(build, env)
        progress["preload_runtime"] = True
    count = progress["preload_units"]
    units = [path / f"lispect-preload-{i:03d}.eln" for i in range((count + 99) // 100)]
    with tempfile.TemporaryDirectory(dir=build) as tmp:
        write_site_load(Path(tmp), path, units)
        target = build / "site-load.el"
        if os.path.lexists(target):
            raise ValueError("Unexpected preload hook in build directory")
        (Path(tmp) / target.name).rename(target)
    print(f"Prepared {count} preload definitions", flush=True)
    return version


def inline_record(name, number, slot, raw):
    # The reader resolves #$ within the compiled object against the original
    # .elc file. This includes documentation on nested anonymous functions.
    owner = json.dumps(name + "c", ensure_ascii=False)
    return f"{owner} ({number} {slot} ".encode() + raw.strip()[1:] + b"\n"


def capture_batches(sites, pattern):
    # Index only on the recovery path. A library can have initializer
    # records even if it did not emit any captured function definitions.
    owners = defaultdict(set)
    for path in sites.glob(pattern):
        for line in path.read_text().split("\n"):
            if line:
                owners[line.partition("\t")[0]].add(path)
    return owners


def replay_manifest(path, name, raw, *, initializers=False):
    """Validate every captured byte range before replacing the old batch."""
    text = path.read_text()
    spans = []
    for line in text.split("\n"):
        if not line:
            continue
        if initializers:
            owner, start, size, digest, *code = line.split("\t")
            if code:
                initializer_source(code, name)
        else:
            owner, _, start, size, digest, _, _ = line.split("\t", 6)
        start, size = int(start), int(size)
        if (owner != name or start < 0 or size <= 0 or start + size > len(raw)
                or hashlib.sha256(memoryview(raw)[start:start+size]).hexdigest() != digest):
            raise ValueError(f"Invalid replay range for {name} in {path}")
        spans.append((start, start + size))
    return text, spans


def publish_replay(name, replay, raw, records, batch, target, initializers):
    # Keep the bytecode and both kinds of offsets at the same revision.
    # Reuse the replay directory for all staging and rollback files.
    definitions, spans = replay_manifest(records, name, raw)
    updates = {batch: definitions}
    if initializers is not None:
        text, more = replay_manifest(records.with_suffix(".tsv.init"), name, raw, initializers=True)
        spans.extend(more)
        updates.update({path: "" for path in sorted(initializers)})
        updates[batch.with_suffix(".tsv.init")] = text
    spans.sort()
    if any(left[1] > right[0] for left, right in zip(spans, spans[1:])):
        raise ValueError(f"Overlapping replay ranges for {name}")
    moves = []
    for index, (path, suffix) in enumerate(updates.items()):
        if path.is_symlink():
            raise ValueError(f"Redirected replay manifest: {path}")
        old = path.read_text() if path.exists() else ""
        kept = "".join(line + "\n" for line in old.split("\n") if line and not line.startswith(name + "\t"))
        if old == kept + suffix and path.exists():
            continue
        stage = replay.parent / f"manifest-{index}"
        stage.write_text(kept + suffix)
        moves.append((stage, path))
    with ExitStack() as rollback:
        for index, (stage, path) in enumerate(moves):
            if path.exists():
                backup = replay.parent / f"previous-{index}"
                path.rename(backup)
                rollback.callback(backup.replace, path)
            else:
                rollback.callback(path.unlink, missing_ok=True)
            stage.replace(path)
        replay.replace(target)
        rollback.pop_all()


def complete_libraries(build, grouped, preloaded, reloads=None):
    """Retry missing on-demand sites after all bytecode providers exist."""
    tree = build / "lisp"
    boot = build / "core/bootstrap-emacs"
    env = dict(build_environment(build), EMACSLOADPATH=str(tree), LISPECT_TREE=str(tree))
    if (build / "lispect-elisp").is_dir():
        env["LISPECT_INITIALIZERS"] = "1"
    report = build / "unconverted.tsv"
    run(boot, "-Q", "--batch", "-l", ROOT / "tools/emacs-inventory.el", tree,
        build / "selected.sexp", report, "--bootstrap-scan", cwd=tree, env=env)
    expected = defaultdict(Counter)
    direct = Counter()
    for line in report.read_text().splitlines():
        kind, name, symbol = line.split("\t")
        if kind in ("bytecode", "macro"):
            expected[name][symbol, kind] += 1
        elif kind in ("preloaded", "preloaded-macro"):
            direct[name, kind] += 1
    if reloads is not None:
        slots = Counter((name, "preloaded-macro" if binding[1] else "preloaded")
                        for name, offsets in reloads.items() for _, binding in offsets.values())
        if direct != slots:
            raise ValueError(f"Preload capture differs from bootstrap: {direct - slots}, {slots - direct}")

    def census(records):
        return Counter((r[3], "macro" if r[4].endswith(" macro)") else "bytecode")
                       for r in records)

    definitions = initializers = None
    for name, required in sorted(expected.items()):
        missing = required - census(grouped.get(name, []))
        if not missing:
            continue
        if name in preloaded:
            raise ValueError(f"Missing preload captures for {name}: {list(missing)}")
        # In the parallel pass, eval-when-compile can see a source
        # closure instead of the final compiled provider. Keep both
        # the old bytes and offsets until the new set is verified.
        with tempfile.TemporaryDirectory(dir=build) as tmp:
            work = Path(tmp)
            (work / "sites").mkdir()
            replay = work / "output.elc"
            records = work / "sites/retry.tsv"
            run(boot, "-Q", "--batch", "--eval",
                "(setq native-comp-jit-compilation nil max-lisp-eval-depth 4200 "
                "org--inhibit-version-check t byte-compile-dest-file-function "
                '(lambda (_) (getenv "LISPECT_REPLAY")))',
                "-l", hook_source(build, "library-capture.el"), "-f", "batch-byte-compile",
                tree / name, cwd=tree, env=dict(env, LISPECT_SITES=str(records),
                                               LISPECT_REPLAY=str(replay)))
            rows = capture_sites(work, providers=grouped, provider_tree=tree).get(name, [])
            if census(rows) != required:
                raise ValueError(f"Incomplete retry for {name}: {required - census(rows)}")
            raw = replay.read_bytes()
            for row in rows:
                verified_site(raw, name, row)
            if definitions is None:
                definitions = capture_batches(build / "sites", "*.tsv")
            batches = list(definitions[name])
            if len(batches) > 1:
                raise ValueError(f"Multiple capture batches for {name}")
            batch = batches[0] if batches else build / "sites" / ("retry-" + hashlib.sha256(
                name.encode()).hexdigest() + ".tsv")
            if "LISPECT_INITIALIZERS" in env and initializers is None:
                initializers = capture_batches(build / "sites", "*.tsv.init")
            publish_replay(name, replay, raw, records, batch, tree / (name + "c"),
                           initializers[name] if initializers is not None else None)
            grouped[name] = rows
            print(f"Recovered {sum(missing.values())} sites in {name}", flush=True)


# Restrict quoted symbols to unambiguous reader spellings. Reconstruct
# mutable strings and lazy autoload documentation pairs on every load.
INIT_STRING = rb'"[ !#-\[\]-~]*"'
INIT_DOC = rb"'\(#\$ \. ([0-9]{1,9})\)"
INIT_CALL = re.compile(
    rb"\n\((?:provide|require|put|add-hook|make-variable-buffer-local|"
    rb"make-obsolete|make-obsolete-variable|custom-autoload|autoload)"
    rb"(?: (?:'[a-zA-Z_][-a-zA-Z_0-9:+*/?!<>]*|nil|t|-?[0-9]{1,9}|"
    + INIT_STRING + rb"|" + INIT_DOC + rb"))+\)")


def init_expression(part):
    def expand(match):
        if match[1]:
            return b"(cons load-file-name " + match[1] + b")"
        return b"(substring " + match[0] + b" 0 nil)"
    return re.sub(INIT_STRING + rb"|" + INIT_DOC, expand, part[1:]).decode("ascii")


INIT_PACKET = re.compile(rb'(\n(?:\((?:defvar|defconst) [^ \n]+ )?)\(byte-code "(?:[^"\\]|\\.)*" (?=\[)', re.S)


def packet_stub(part, unit, slot):
    # Replace only the instruction prefix. The vector and stack limit keep
    # their original positions, as do defvar/defconst and any documentation.
    match = INIT_PACKET.match(part)
    if not match:
        raise ValueError("Unexpected byte-code packet layout")
    prefix = match[1] + f"(lispect--b {unit} {slot} ".encode()
    if len(prefix) == match.end() + 1:
        # The opening bracket of the vector terminates the slot number.
        # A two-instruction variable lookup needs this final byte.
        prefix = prefix[:-1]
    if len(prefix) > match.end():
        raise ValueError("No room for initializer dispatch")
    return prefix.ljust(match.end()) + part[match.end():]


PACKET_CODE = re.compile(r"(?:[0-9]+|\([0-9]+(?: \([0-9]+(?: [0-9]+)+\))+\))(?: [0-9]+){2,}")


def initializer_source(fields, name):
    if not PACKET_CODE.fullmatch(fields[0]):
        raise ValueError(f"Invalid initializer code in {name}")
    if len(fields) == 1:
        return fields[0]
    # The byte compiler visits a parent before its children. Rebuild
    # each private pool separately, rejecting orphan or duplicate indices.
    nodes = {(): []}
    for field in fields[1:]:
        row = re.fullmatch(r"([0-9]+(?:\.[0-9]+)*) ([0-9]+) ([0123])(?::([0-9]+))? (.+)", field)
        if not row:
            raise ValueError(f"Invalid initializer closure in {name}")
        body, separator, interactive = row[5].partition(" | ")
        if (not PACKET_CODE.fullmatch(body) or bool(separator) != (row[3] == "3")
                or (separator and not PACKET_CODE.fullmatch(interactive))):
            raise ValueError(f"Invalid initializer metadata in {name}")
        path = tuple(map(int, row[1].split(".")))
        if path in nodes or path[:-1] not in nodes or len(path) > 64:
            raise ValueError(f"Invalid closure path in {name}")
        nodes[path] = []
        doc = f"(command ({interactive}))" if separator else row[3]
        if row[4]:
            doc = f"(proto {doc} {row[4]})"
        nodes[path[:-1]].append((path, f"{row[2]} {doc}", body))

    def children(parent):
        return "".join(f" ({path[-1]} {meta} ({code}){children(path)})"
                       for path, meta, code in nodes[parent])

    return f"nested ({fields[0]}){children(())}"


def initializer_batches(packets, jobs):
    # Packet text is ASCII. Keep a single large closure intact, and limit
    # both memory per worker and the number of tiny process launches.
    limit = min(1024, max(128, (len(packets) + jobs - 1) // jobs))
    group, size = [], 0
    for packet in packets:
        n = len(packet[1]) + 3
        if group and (len(group) >= limit or size + n > 512 * 1024):
            yield group
            group, size = [], 0
        group.append(packet)
        size += n
    if group:
        yield group


def initializer_records(build, jobs=1):
    records = defaultdict(list)
    packets = []
    for batch in sorted((build / "sites").glob("*.tsv.init")):
        for line in batch.read_text().splitlines():
            name, start, size, digest, *code = line.split("\t")
            path = Path(name)
            if path.is_absolute() or ".." in path.parts or path.suffix != ".el" or str(path) != name:
                raise ValueError(f"Invalid initializer library: {name}")
            record = [int(start), int(size), digest]
            records[name].append(record)
            if code:
                packets.append((record, initializer_source(code, name), len(code) - 1))
    def lower(group):
        source = "".join(f"({code})\n" for _, code, _ in group)
        lowered = subprocess.check_output([BIN / "lispect-emacs", "lower-init", "-"],
                                          input=source, text=True).splitlines()
        if len(lowered) != len(group):
            raise ValueError("Incomplete Lispect initializer translation")
        for (row, _, nested), expression in zip(group, lowered):
            if nested:
                if (not expression.startswith(("(let ((lp-pool (copy-sequence lp-pool))) ",
                                               "(let ((lp-pool (vconcat lp-pool "))
                        or expression.count("(aset lp-pool ") != nested):
                    raise ValueError("Incomplete nested Lispect initializer")
            elif not re.fullmatch(r"host-(?:[0-9]+|frame)|\(:lispect-(?:init|flow) lp-pool .+\)", expression):
                raise ValueError("Invalid Lispect initializer translation")
            row.append(expression)

    # Each worker owns disjoint rows, already in their loader order.
    if packets:
        with ThreadPoolExecutor(max_workers=jobs) as pool:
            list(pool.map(lower, initializer_batches(packets, jobs)))
    return records


def initializers(raw, records, first, slot_count=0):
    end = 0
    for start, size, digest, *code in sorted(records):
        stop = start + size
        part = raw[start:stop]
        if (start < end or size <= 0 or stop > len(raw)
                or hashlib.sha256(part).hexdigest() != digest):
            raise ValueError(f"Invalid initializer span at {start}")
        end = stop
        chunk, slot = divmod(slot_count, 100)
        unit = first + chunk
        sym = f"lispect--init-{unit}-{slot}"
        if code:
            if code[0].startswith("host-"):
                raise ValueError(f"Unsupported initializer at {start}: {code[0]}")
            stub = packet_stub(part, unit, slot)
            form = f"(defun {sym} (lp-pool) {code[0]})"
        elif INIT_CALL.fullmatch(part):
            stub = f"\n(lispect--i {unit} {slot})".encode()
            form = f"(defun {sym} () {init_expression(part)})"
        else:
            continue
        if len(stub) > size:
            raise ValueError(f"Initializer dispatch does not fit at {start}")
        yield start, size, unit, slot, sym, form, stub.ljust(size)
        slot_count += 1


def patch_library(build, name, raw, edits, sites, first, rows, forms):
    data = bytearray(raw)
    for start, size, stub in edits:
        data[start:start+size] = stub.ljust(size)
    before = len(rows)
    for start, size, unit, slot, sym, form, stub in initializers(raw, sites, first, before):
        if data[start:start+size] != raw[start:start+size]:
            raise ValueError(f"Overlapping initializer in {name}")
        data[start:start+size] = stub
        forms[unit].append(form)
        arity = int(form.startswith(f"(defun {sym} (lp-pool) "))
        rows.append(f"{name}\t{sym}\t{unit}\t{slot}\t{start}\t{size}\t(({arity} . {arity}) nil nil)\n")
    if edits or len(rows) != before:
        patch = build / "library-patches" / (name + "c")
        patch.parent.mkdir(parents=True, exist_ok=True)
        REBUILD["save"](patch, data)
        return True
    return False


def write_initializers(build, rows, forms):
    if not rows:
        raise ValueError("No native library initializers captured")
    for number, group in forms.items():
        PLAN["save"](build / "libraries" / f"lib-{number}.el",
                     ";;; -*- lexical-binding: t; -*-\n" + "\n".join(group) + "\n")
    PLAN["save"](build / "initializers.tsv", "".join(rows))
    print(f"Prepared {len(rows)} native initializers in {len(forms)} units", flush=True)


def preload_ranges(build, ranges):
    # The last binding in a file wins. Earlier definitions still have to
    # run at their original sites and are compiled as ordinary lazy slots.
    selected = {}
    for rows in PLAN["preload_units"](build).values():
        for name, sym, macro in rows:
            if (name, sym) in selected:
                raise ValueError(f"Duplicate preload {name} {sym}")
            selected[name, sym] = (len(selected), macro)
    sites = defaultdict(dict)
    for name, records in ranges.items():
        for row in sorted(records):
            binding = selected.get((name, row[3]))
            if binding is not None:
                if row[0] in sites[name]:
                    raise ValueError(f"Duplicate preload offset in {name}")
                sites[name][row[0]] = (row, binding)
    for name, offsets in sites.items():
        last = {row[3]: start for start, (row, _) in offsets.items()}
        for start, (row, _) in list(offsets.items()):
            if last[row[3]] != start:
                del offsets[start]
    return sites


def preload_stub(data, name, row, binding):
    start, size, digest, sym, signature, _ = row
    index, macro = binding
    prefix = "'(macro . #[" if macro else "#["
    raw = data[start:start+size]
    if (start < 0 or len(raw) != size or signature.endswith(" macro)") != macro
            or not raw.startswith(f"\n(defalias '{sym} {prefix}".encode())
            or hashlib.sha256(raw).hexdigest() != digest):
        raise ValueError(f"Preload mismatch for {name} {sym} at {start}")
    # A defalias can override the function's own docstring. The byte
    # compiler encodes that fourth argument as a lazy file reference.
    doc = re.search(rb"\] (\'\(#\$ \. -?\d+\))\)$", raw)
    suffix = b" " + doc[1] + b")" if doc else b")"
    stub = f"\n(defalias '{sym} (lispect--p {index})".encode() + suffix
    if len(stub) > size:
        stub = f"\n(defalias'{sym}(lispect--p {index})".encode() + suffix
    if len(stub) > size:
        raise ValueError(f"Preload slot does not fit {name} {sym}")
    return stub


def prepare_libraries(build, stage, captures, jobs, ranges, *, output_root=None):
    """Replace exactly the bytecode definitions recorded by the compiler."""
    preloaded = set((build / "preloaded.txt").read_text().splitlines())
    if "subr.el" not in preloaded:
        raise ValueError("missing preloaded library census")
    # A preloaded file can define a temporary macro or a function later
    # replaced by a different file. Keep that site native on explicit
    # reload without installing it over the final dumped binding.
    reloads = preload_ranges(build, ranges)
    grouped = {}
    for name, records in captures.items():
        if name in reloads:
            records = [row for row in records if row[0] not in reloads[name]]
        if records:
            grouped[name] = records
    complete_libraries(build, grouped, preloaded, reloads)
    providers = inline_providers(grouped)
    lookup = inline_lookup(build)
    output_root = output_root or build
    sources = output_root / "libraries"
    sources.mkdir()
    output = stage / "lispect"
    output.mkdir(parents=True)
    patches = output_root / "library-patches"
    patches.mkdir()
    count, changed, manifest = 0, 0, []
    translated = (build / "lispect-elisp").is_dir()
    packets = initializer_records(build, jobs) if translated else {}
    init_rows, init_forms = [], defaultdict(list)
    templates = bytearray()
    # Bound the size of top_level_run and its relocation pool. A large
    # library may span multiple ELNs, each registered at its own first use.
    limit = 100
    reload_manifest = []
    # Every accepted group occupies ceil(n / limit) slots in the unit
    # numbering. Reserve that range before visiting the first initializer.
    first_init = sum((len(records) + limit - 1) // limit for records in grouped.values())
    for name in sorted(grouped.keys() | reloads.keys() | packets.keys()):
        records = grouped.get(name, [])
        original = (build / "lisp" / (name + "c")).read_bytes()
        edits = []
        inline_names = inline_optimizers(original)
        last = 0
        accepted = []
        for record in sorted(records):
            start, size, _, sym, signature, _ = record
            if start < last:
                raise ValueError(f"overlapping definition for {name} {sym} at {start}")
            form = verified_site(original, name, record)
            last = start + size
            chunk, slot = divmod(len(accepted), limit)
            number = count + chunk
            loader = "lispect--macro" if form.startswith("(defmacro ") else "lispect--fn"
            stub = f"\n(defalias '{sym} ({loader} {number} {slot}))".encode()
            if len(stub) > size:
                # Both quote and open parenthesis terminate a symbol in
                # the Emacs reader. Tiny bytecode bodies can need both bytes.
                stub = f"\n(defalias'{sym}({loader} {number} {slot}))".encode()
                if len(stub) > size:
                    raise ValueError(f"Native loader does not fit {name} {sym} at {start}")
            if loader == "lispect--fn" and sym.encode() in inline_names:
                # Preserve the byte optimizer's input as inert data. The
                # runtime definition in the library is the native slot.
                templates.extend(inline_record(name, number, slot, original[start:last]))
            accepted.append(form)
            # Emacs stores absolute offsets into .elc for lazy doc strings.
            edits.append((start, size, stub))
            manifest.append(f"{name}\t{sym}\t{number}\t{slot}\t{start}\t{size}\t{signature}\n")
        for start, (row, binding) in reloads.get(name, {}).items():
            edits.append((start, row[1], preload_stub(original, name, row, binding)))
            reload_manifest.append(f"{name}\t{row[3]}\t{binding[0]}\t{start}\t{row[1]}\t{row[2]}\n")
        imports = inline_imports(build, name) if accepted else set()
        for start in range(0, len(accepted), limit):
            forms = accepted[start:start+limit]
            source = sources / f"lib-{count}.el"
            source.write_text(";;; -*- lexical-binding: t; -*-\n" + "\n".join(forms) + "\n")
            helpers = library_inlines(lookup, providers, name, forms, original, imports)
            if helpers:
                private = source.with_suffix(".inline.el")
                private.write_text("\n".join(helpers) + "\n")
            count += 1
        if edits:
            end = 0
            for start, size, _ in sorted(edits):
                if start < end:
                    raise ValueError(f"Overlapping library slots in {name}")
                end = start + size
        if edits or name in packets:
            changed += patch_library(output_root, name, original, edits, packets.get(name, ()),
                                     first_init, init_rows, init_forms)
    if translated:
        if count != first_init:
            raise ValueError("Unexpected library unit count before initializers")
        write_initializers(output_root, init_rows, init_forms)
    (output_root / "reloads.tsv").write_text("".join(reload_manifest))
    (output / "inline.dat").write_bytes(templates)
    (output_root / "libraries.tsv").write_text("".join(manifest))
    print(f"Prepared {len(manifest)} definitions in {count} units for {changed} libraries", flush=True)


def elisp_inputs(kit, inventory=None):
    """Check the full loader inventory before starting any compiler."""
    names = (kit / "elisp.txt").read_text().splitlines()
    if not names or len(names) != len(set(names)):
        raise ValueError("Missing or duplicate Elisp modules")
    modules = kit / "elisp"
    paths = [Path(name) for name in names]
    if any(p.is_absolute() or ".." in p.parts or p.suffix != ".el" or str(p) != n
           or (p.parts[0] not in {"lisp", "etc"} and n != "site-lisp/subdirs.el")
           for p, n in zip(paths, names)):
        raise ValueError("Invalid Elisp module path")
    expected = {p.with_suffix(".lisp") for p in paths}
    if inventory is None:
        inventory = set(kit.rglob("*"))
    actual = {p.relative_to(modules) for p in inventory if p.suffix == ".lisp" and modules in p.parents}
    bytecode = (kit / "bytecode.txt").read_text().splitlines()
    if (not bytecode or len(set(bytecode)) != len(bytecode) or expected != actual
            or not {"lisp/" + n for n in bytecode} <= set(names)
            or "lisp/loadup.el" not in names):
        raise ValueError("Incomplete Lispect Elisp project")
    if any(p.name.endswith((".el", ".el.gz")) for p in inventory):
        raise ValueError("Mixed raw and translated Elisp project")
    for name in expected:
        path = modules / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Invalid Lispect module: {path}")
        with path.open("rb") as source:
            if source.read(16) != b"(elisp-module 1)":
                raise ValueError(f"Missing Lispect module header: {name}")
    return paths


def project_elisp(kit, build, lib, jobs, paths):
    """Materialize Emacs loader inputs only from the Lispect module tree."""
    records = {}
    modules = kit / "elisp"
    if any(lib.parent.rglob("*.el")) or any(lib.parent.rglob("*.el.gz")):
        raise ValueError("Mixed raw and translated Elisp project")
    def project(program, content, text):
        name = program.relative_to(modules).with_suffix(".el")
        out = lib.parent / name
        out.parent.mkdir(parents=True, exist_ok=True)
        REBUILD["save"](out, text)
        os.utime(out, (0, 0))
        records[str(name)] = [hashlib.sha256(content).hexdigest(), hashlib.sha256(text).hexdigest()]
    programs = [modules / path.with_suffix(".lisp") for path in paths]
    PLAN["translate_files"](programs, jobs, BIN / "lispect-emacs", "project-elisp", project)
    if records.keys() != {str(path) for path in paths}:
        raise ValueError("Incomplete Elisp projection")
    PLAN["save"](build / "projected.json", json.dumps(records, sort_keys=True))
    (build / "lispect-elisp").mkdir()


def verify_resources(kit, build, contents):
    """Compare the complete packaged tree to the inputs used by the loader."""
    records = json.loads((build / "projected.json").read_text())
    expected = (kit / "elisp.txt").read_text().splitlines()
    if len(expected) != len(records) or set(expected) != records.keys():
        raise ValueError("Elisp inventory changed during compilation")
    base = kit / "Contents/Resources"
    target = contents / "Resources"
    assets = {p.relative_to(base) for p in base.rglob("*") if p.is_file()}
    sources = {Path(name) for name in expected}
    libraries = {Path("lisp", name).with_suffix(".elc")
                 for name in (kit / "bytecode.txt").read_text().splitlines()}
    actual = {p.relative_to(target) for p in target.rglob("*") if p.is_file()}
    if actual != assets | sources | libraries:
        raise ValueError("Missing or unexpected packaged Emacs resource")
    for name in sources:
        module = kit / "elisp" / name.with_suffix(".lisp")
        if records[str(name)] != [REBUILD["digest"](module), REBUILD["digest"](target / name)]:
            raise ValueError(f"Elisp projection changed: {name}")
    for name in assets:
        if REBUILD["digest"](base / name) != REBUILD["digest"](target / name):
            raise ValueError(f"Resource changed: {name}")
    for name in ("Info.plist", "PkgInfo", "MacOS/libexec/rcs2log"):
        if REBUILD["digest"](kit / "Contents" / name) != REBUILD["digest"](contents / name):
            raise ValueError(f"Bundle file changed: {name}")
    print(f"Verified {len(assets)} assets and {len(sources)} projected Elisp sources")


def stage_inputs(kit, app, build, jobs, paths, runtime):
    app.mkdir()
    if kit.stat().st_dev == app.stat().st_dev:
        run("cp", "-cR", kit / "Contents", app / "Contents")
    else:
        shutil.copytree(kit / "Contents", app / "Contents")
    contents = app / "Contents"
    (contents / "Frameworks").mkdir(exist_ok=True)
    # During dump the compression handler cannot yet be autoloaded.
    # Expand sources in an isolated tree, keeping bytecode newer.
    staging = build / "lisp"
    if paths:
        project_elisp(kit, build, contents / "Resources/lisp", jobs, paths)
    if (build / "lispect-elisp").is_dir():
        # Private copy-on-write staging on the same APFS volume.
        run("cp", "-cR", contents / "Resources/lisp", staging)
    else:
        shutil.copytree(contents / "Resources/lisp", staging,
                        ignore=shutil.ignore_patterns("*.el.gz"))
    lib = contents / "Resources/lisp"
    for source in lib.rglob("*.el.gz"):
        plain = staging / source.relative_to(lib).with_suffix("")
        with gzip.open(source, "rb") as inp, plain.open("xb") as out:
            shutil.copyfileobj(inp, out)
        os.utime(plain, (0, 0))
    (build / "native-lisp").mkdir()
    (build / "home").mkdir()
    if runtime is not None:
        project_hooks(runtime, build)


def stage_link(kit, dest, config, jobs, paths, runtime, verified, marker):
    # Keep the verified objects and the lock until projection and signing
    # succeed. No bootstrap process may see temporary resource paths.
    build = dest / "build"
    app = dest / "Lispect.app"
    complete = dest / "native.complete"
    if os.path.lexists(complete) or os.path.lexists(app):
        raise ValueError("Unexpected files in pending native build")
    with tempfile.TemporaryDirectory(dir=dest) as tmp:
        candidate = Path(tmp) / app.name
        # The linker reads only verified native objects. Finish the link,
        # fingerprint and signature before projecting thousands of sources.
        helpers = Path(tmp) / "helpers"
        helpers.mkdir()
        link(build, helpers, config["link"], config.get("helper_links", {}), jobs, verified)
        inputs = Path(tmp) / "inputs"
        inputs.mkdir()
        stage_inputs(kit, candidate, inputs, jobs, paths, runtime)
        for name, folder in PROGRAMS.items():
            if folder:
                target = candidate / "Contents/MacOS" / folder / name
                if os.path.lexists(target):
                    raise ValueError(f"Unexpected packaged helper: {name}")
                target.parent.mkdir(parents=True, exist_ok=True)
                (helpers / name).rename(target)
        (inputs / "etc").symlink_to(app / "Contents/Resources/etc")
        moves = [(src, build / src.name) for src in inputs.iterdir()] + [(candidate, app)]
        if os.path.lexists(complete) or any(os.path.lexists(dst) for _, dst in moves):
            raise ValueError("Unexpected files in pending native build")
        moved = []
        try:
            for src, dst in moves:
                src.rename(dst)
                moved.append((src, dst))
            marker.rename(complete)
        except BaseException:
            for src, dst in reversed(moved):
                dst.rename(src)
            raise


def stage_libraries(build, captures, jobs, ranges):
    # These outputs are derived from one coherent capture. A failure in
    # a late initializer must not leave stale slot tables in the next run.
    with tempfile.TemporaryDirectory(dir=build) as tmp:
        folder = Path(tmp)
        prepare_libraries(build, folder / "staged", captures, jobs, ranges, output_root=folder)
        with ExitStack() as rollback:
            for source in list(folder.iterdir()):
                target = build / source.name
                if os.path.lexists(target):
                    raise ValueError(f"Unexpected existing library input: {target}")
                source.rename(target)
                rollback.callback(target.rename, source)
            rollback.pop_all()


def capture_key(kit, dest, progress):
    # Hash only on failure/retry. The absolute build path and the whole
    # isolated tree (including partial batches) must match before reuse.
    fingerprint = runpy.run_path(str(ROOT / "tools/emacs-compile.py"))["fingerprint"]
    inputs = [kit, dest, BIN / "lispect-emacs", Path(__file__), ROOT / "tools/emacs-inventory.el"]
    if not (dest / "build/runtime").is_dir():
        inputs.extend(ROOT / "emacs" / (name + ".el") for name in HOOKS)
    return REBUILD["key"]([progress, fingerprint(inputs, dest / "build/capture.pending")])


def dump(kit, dest, jobs, progress=None):
    build = dest / "build"
    env = build_environment(build)
    pending = build / "capture.pending"
    progress = {} if progress is None else progress
    try:
        if not progress.get("bytecode"):
            byte_compile(kit, dest, jobs, env, progress)
            progress["bytecode"] = True
        ranges = {}
        captures = capture_sites(build, ranges=ranges)
        if not progress.get("version"):
            progress["version"] = prepare_preloads(build, env, captures, progress)
        stage_libraries(build, captures, jobs, ranges)
        del captures, ranges
    except (OSError, ValueError, subprocess.CalledProcessError):
        PLAN["save"](pending, json.dumps({"progress": progress, "key": capture_key(kit, dest, progress)}))
        raise
    PLAN["save"](build / "strict.pending", progress["version"])
    if pending.is_file():
        pending.unlink()
    finish(dest, jobs)


def resume_capture(dest, jobs, plan):
    build = dest / "build"
    receipt = build / "capture.pending"
    complete = dest / "native.complete"
    if (receipt.is_symlink() or complete.is_symlink() or not complete.is_file()
            or (build / "strict.pending").exists() or (build / "strict.complete").exists()):
        raise ValueError("Invalid capture checkpoint")
    kit = Path(complete.read_text())
    saved = json.loads(receipt.read_text())
    progress = saved.get("progress")
    if not isinstance(progress, dict):
        raise ValueError("Missing capture progress")
    if saved.get("key") != capture_key(kit, dest, progress):
        raise ValueError("Capture inputs or results changed since failure")
    print(f"Resume capture: {len(progress.get('done', []))} completed batches", flush=True)
    if plan:
        print("Plan only. No compiler or Emacs process started.")
        return
    dump(kit, dest, jobs, progress)


def build_environment(build):
    env = isolated_environment()
    env.update(LC_ALL="C", HOME=str(build / "home"), EMACSDATA=str(build / "etc"),
               EMACSDOC=str(build / "etc"), EMACSPATH=str(build / "core"))
    return env


def publish_libraries(build, lib):
    patches = build / "library-patches"
    manifest = build / "bytecode.txt"
    if not manifest.exists():
        # Earlier pending builds already populated the bundle before capture.
        shutil.copytree(patches, lib, dirs_exist_ok=True)
        return
    with ExitStack() as rollback:
        for name in manifest.read_text().splitlines():
            rel = Path(name)
            if rel.is_absolute() or ".." in rel.parts or rel.suffix != ".el":
                raise ValueError(f"Invalid publication path: {name}")
            rel = rel.with_suffix(".elc")
            out = lib / rel
            if os.path.lexists(out):
                raise ValueError(f"Refusing to replace a library: {out}")
            patch = patches / rel
            if patch.is_file():
                patch.rename(out)
                rollback.callback(out.rename, patch)
            else:
                rollback.callback(out.unlink, missing_ok=True)
                shutil.copy2(build / "lisp" / rel, out)
        rollback.pop_all()


def dump_preloads(build, stage, path, bin_dir, frameworks, env):
    """Keep the ELN cache intact if final loadup or dumping fails."""
    preloads = stage / "preloaded"
    local = build / path / "preloaded"
    hook = build / "lisp/site-load.el"
    if (not preloads.is_dir() or preloads.is_symlink() or os.path.lexists(local)
            or os.path.lexists(hook) or local.parent.is_symlink()):
        raise ValueError("Unexpected preload staging path")
    local.parent.mkdir(parents=True, exist_ok=True)
    executable = build / "core/emacs"
    original = build / "core/temacs"
    if os.path.lexists(executable):
        if executable.is_symlink() or REBUILD["digest"](executable) != REBUILD["digest"](original):
            raise ValueError("Unexpected local Emacs executable")
    else:
        run("cp", "-cp", original, executable)
    # loadup.el records separate installed and local names. Only the
    # local path is accessed until the installed executable first runs.
    preloads.rename(local)
    try:
        os.link(build / "site-load.el", hook)
        try:
            with (build / "dump.log").open("wb") as log:
                run("./temacs", "-batch", "-l", "loadup", "--temacs=pdump",
                    "--bin-dest", str(bin_dir) + "/", "--eln-dest", str(frameworks) + "/",
                    cwd=build / "core", stdout=log, stderr=subprocess.STDOUT, env=env)
            dump = build / "core/emacs.pdmp"
            if not dump.is_file() or dump.is_symlink() or not dump.stat().st_size:
                raise ValueError("Missing Emacs dump after loadup")
        finally:
            hook.unlink()
    finally:
        local.rename(preloads)


def assemble_bundle(dest, version):
    build = dest / "build"
    contents = dest / "Lispect.app/Contents"
    bin_dir = contents / "MacOS"
    path = Path("native-lisp", version)
    units = contents / "Frameworks" / path
    local = build / path / "preloaded"
    stage = build / "staged"
    with ExitStack() as rollback:
        if os.path.lexists(units) or os.path.lexists(local):
            raise ValueError("Unexpected existing native library path")
        units.parent.mkdir(parents=True, exist_ok=True)
        stage.rename(units)
        rollback.callback(units.rename, stage)
        local.symlink_to(units / "preloaded", target_is_directory=True)
        rollback.callback(local.unlink)
        for src, out in ((build / "core/temacs", bin_dir / "Emacs"),
                         (build / "core/emacs.pdmp", bin_dir / "libexec/Emacs.pdmp")):
            if os.path.lexists(out):
                raise ValueError(f"Unexpected existing bundle file: {out}")
            rollback.callback(out.unlink, missing_ok=True)
            run("cp", "-cp", src, out)
        publish_libraries(build, contents / "Resources/lisp")
        rollback.pop_all()


def bundle_key(dest, version, phase):
    """Record only failed candidates. A normal build needs no extra scan."""
    build = dest / "build"
    fingerprint = runpy.run_path(str(ROOT / "tools/emacs-compile.py"))["fingerprint"]
    inputs = [dest / "Lispect.app", build / "selected.sexp", BIN / "lispect-emacs"]
    if phase == "assemble":
        inputs.extend(build / part for part in ("staged", "core/temacs", "core/emacs.pdmp",
                                               "bytecode.txt", "library-patches", "lisp"))
    else:
        inputs.extend(build / "lisp" / name for name in ("simple.el", "replace.el", "subr.el"))
    return REBUILD["key"]([version, phase, (build / "lispect-elisp").is_dir(), fingerprint(inputs)])


def complete_bundle(dest, version, phase):
    build = dest / "build"
    receipt = build / "bundle.pending"
    try:
        if phase == "assemble":
            assemble_bundle(dest, version)
            phase = "sign"
        if phase == "sign":
            run("codesign", "--force", "--deep", "--sign", "-", dest / "Lispect.app")
            phase = "verify"
        verify_bundle(dest, version)
    except (OSError, ValueError, subprocess.CalledProcessError):
        if phase != "assemble" or (build / "bytecode.txt").is_file():
            PLAN["save"](receipt, json.dumps({"phase": phase, "key": bundle_key(dest, version, phase)}))
        raise
    (build / "strict.pending").rename(build / "strict.complete")
    if receipt.is_file():
        receipt.unlink()


def finish(dest, jobs, *, plan=False):
    build = dest / "build"
    if (build / "capture.pending").is_file():
        return resume_capture(dest, jobs, plan)
    pending = build / "strict.pending"
    if pending.is_symlink() or not pending.is_file():
        raise ValueError("No pending strict compilation in this work directory")
    version = pending.read_text()
    if not re.fullmatch(r"[0-9_]+-[0-9a-f]+", version):
        raise ValueError("Invalid pending native ABI")
    app = dest / "Lispect.app"
    contents = app / "Contents"
    bin_dir = contents / "MacOS"
    frameworks = contents / "Frameworks"
    path = Path("native-lisp", version)
    stage = build / "staged"
    receipt = build / "bundle.pending"
    if receipt.is_symlink() or (build / "strict.complete").exists():
        raise ValueError("Invalid pending bundle state")
    if receipt.is_file():
        saved = json.loads(receipt.read_text())
        if (saved.get("phase") not in ("assemble", "sign", "verify")
                or saved.get("key") != bundle_key(dest, version, saved["phase"])):
            raise ValueError("Bundle or verification inputs changed since failure")
        if plan:
            print(f"Pending ABI {version}, resume bundle {saved['phase']}. Plan only.")
            return
        complete_bundle(dest, version, saved["phase"])
        return
    env = build_environment(build)
    if (bin_dir / "Emacs").exists() or (frameworks / path).exists():
        raise ValueError("Will not replace a published build")
    if plan:
        rows = PLAN["units"](build)
        for src in [build / "core/temacs", build / "core/bootstrap-emacs",
                    build / "site-load.el", build / "inline.el", *rows]:
            if src.is_symlink() or not src.is_file():
                raise ValueError(f"Missing or redirected ELN input: {src}")
        print(f"Pending ABI {version}, {len(rows)} ELN units, {sum(map(len, rows.values()))} definitions")
        print("ELN compiler:", PLAN["TOOL"], "(missing)" if not PLAN["TOOL"].is_file() else "")
        print("Plan only. ABI probe, compilation, dump and signing were skipped.")
        return
    PLAN["compile_units"](build, stage, jobs, env)
    dump_preloads(build, stage, path, bin_dir, frameworks, env)
    complete_bundle(dest, version, "assemble")


def verify_bundle(dest, version):
    """Audit the signed bundle separately from the unsigned link cache."""
    build = dest / "build"
    app = dest / "Lispect.app"
    bin_dir = app / "Contents/MacOS"
    lib = app / "Contents/Resources/lisp"
    units = app / "Contents/Frameworks/native-lisp" / version / "preloaded"
    env = dict(isolated_environment(), HOME=str(build / "home"))
    run("codesign", "--verify", "--deep", "--strict", app)
    run(bin_dir / "Emacs", "-Q", "--batch", "-l", ROOT / "tests/emacs-preload.el", units,
        build / "selected.sexp", env=env)
    run(bin_dir / "Emacs", "-Q", "--batch", "-l", ROOT / "tools/emacs-inventory.el",
        lib, build / "selected.sexp", build / "definitions.tsv", env=env)

    exe = dest / "Lispect.app/Contents/MacOS/Emacs"
    if os.path.lexists(dest / "editor"):
        raise ValueError("Unexpected existing editor commands")
    # Publish only tested commands. A failed compile or smoke test must
    # leave the same path available to the next verification attempt.
    with tempfile.TemporaryDirectory(dir=dest) as tmp:
        editor = Path(tmp) / "editor"
        editor.mkdir()
        translated = (build / "lispect-elisp").is_dir()
        program = editor / ("commands.lisp" if translated else "commands.el")
        REBUILD["save"](program, extract(build, "extract-editor-ir" if translated else "extract-editor"))
        run(BIN / "lispect-emacs", "eln-strict", program, editor / "commands.eln",
            "--emacs=" + str(exe), env=env)
        run(exe, "-Q", "--batch", "-l", ROOT / "tests/emacs-editor.el",
            env=dict(env, LISPECT_EDITOR_ELN=str(editor / "commands.eln")))
        editor.rename(dest / "editor")
    print(f"Rebuilt {exe}")


def check_mixed(dest, jobs):
    """Build the optional compatibility tree outside the signed app."""
    exe = dest / "Lispect.app/Contents/MacOS/Emacs"
    build = dest / "build"
    out = dest / "eln"
    if not (build / "strict.complete").is_file() or not exe.is_file() or not (build / "lisp").is_dir():
        raise ValueError("expected a rebuilt Lispect Emacs work directory")
    if out.is_symlink() or not 1 <= jobs <= 64:
        raise ValueError("expected a local eln directory and 1..64 jobs")
    run(sys.executable, ROOT / "tools/emacs-tree.py", BIN / "lispect-emacs",
        exe, build / "lisp", out, str(jobs), "1")


def project_inputs(kit, config, *, native_only=False):
    """Use the same project contract for compile --plan and actual rebuilds."""
    if not isinstance(config, dict) or config.get("format") != FORMAT:
        raise ValueError("incompatible Emacs kit")
    inventory = set(kit.rglob("*"))
    for path in inventory:
        if path.is_symlink() or path.suffix in {".c", ".m", ".o", ".a", ".ll", ".pdmp", ".elc", ".eln", ".dylib"}:
            raise ValueError(f"unexpected build input: {path}")
    if config.get("elisp") != ("lispect-elisp-1" if (kit / "elisp.txt").is_file() else None):
        raise ValueError("Missing or unknown Elisp frontend")
    if ("native" in config or "native_sources" in config) and config.get("native") != NATIVE_FORMAT:
        raise ValueError("Unknown native module format")
    required = {kit / name for name in ("core.lisp", "posix.lisp", "primitives.lisp")}
    groups = {}
    for group in ("core", "gnu", "helpers"):
        folder = kit / group
        names = REBUILD["objects"](folder)
        groups[group] = names
        required.update(folder / Path(name).with_suffix(".lisp") for name in names)
    if not native_only:
        links = config.get("helper_links", {})
        if (not isinstance(links, dict) or any(not isinstance(flags, list)
                or any(not isinstance(flag, str) for flag in flags)
                for flags in (config.get("link"), *links.values()))):
            raise ValueError("Invalid Emacs linker settings")
        for group, needed in (("helpers", {p + ".o" for p in (*PROGRAMS, "pop")}),
                              ("gnu", {"fingerprint.o"}), ("core", {"emacs.o", "eval.o", "alloc.o", "pdumper.o"})):
            missing = needed.difference(groups[group])
            if missing:
                raise ValueError(f"Missing {group} manifest entries: {sorted(missing)}")
        required.update(kit / name for name in (
            "bytecode.txt", "Contents/Info.plist", "Contents/PkgInfo",
            "Contents/MacOS/libexec/rcs2log", "Contents/Resources/etc/DOC"))
        if config.get("elisp"):
            required.update(kit / "Contents/Resources/info" / file for file in ("dir", "emacs.info.gz"))
    missing = sorted(str(p.relative_to(kit)) for p in required
                     if p not in inventory or not p.is_file() or not p.stat().st_size)
    if missing:
        raise ValueError("Missing or empty project inputs: " + ", ".join(missing))
    if config.get("native") == NATIVE_FORMAT:
        for group, names in groups.items():
            originals = source_names(config, group, names)
            for name in names:
                path = kit / group / Path(name).with_suffix(".lisp")
                with path.open("rb") as stream:
                    check_native_header(stream, path.relative_to(kit), originals.get(name))
    runtime = runtime_inputs(kit, config)
    if "native_sources" in config and runtime is None:
        raise ValueError("Missing project runtime for configured Lispect ports")
    paths = elisp_inputs(kit, inventory) if config.get("elisp") else []
    if paths and not native_only:
        early = {Path("lisp/emacs-lisp") / (n + ".el") for n in ("macroexp", "cconv", "byte-opt", "bytecomp")}
        early.update(Path("lisp") / (n + ".el") for n in ("subr", "simple", "replace"))
        absent = early.difference(paths)
        if absent:
            raise ValueError("Missing bootstrap or editor sources: " + ", ".join(map(str, sorted(absent))))
    return runtime, paths, groups


def compile_native(kit, build, jobs, groups, runtime):
    tasks = []
    for group in groups:
        edge = (runtime or ROOT / "emacs") / "closure-dispatch.lisp" if group == "core" else None
        tasks.extend(REBUILD["unit_jobs"](BIN / "lispect-unit", kit / group, build / group, edge))
    tasks.extend(port_jobs(kit, build / "core", runtime))
    verified = REBUILD["run_jobs"](build, tasks, jobs, [BIN / "lispect-unit", BIN / "lispect-core", Path(__file__)])
    if any(REBUILD["objects"](kit / g) != groups[g] or REBUILD["objects"](build / g) != groups[g] for g in groups):
        raise ValueError("Native object inventory changed during compilation")
    return verified


def rebuild(kit, dest, jobs, *, native_only=False):
    config = json.loads((kit / 'kit.json').read_text())
    runtime, paths, groups = project_inputs(kit, config, native_only=native_only)
    if kit in dest.parents:
        raise ValueError("use a separate destination")
    with REBUILD["prepare"](dest, kit) as marker:
        build = dest / "build"
        verified = compile_native(kit, build, jobs, groups, runtime)
        if json.loads((kit / "kit.json").read_text()) != config:
            raise ValueError("native build manifest changed during compilation")
        if native_only:
            return
        stage_link(kit, dest, config, jobs, paths, runtime, verified, marker)
    dump(kit, dest, jobs)


if __name__ == '__main__' and sys.argv[1:2] in (["retry"], ["check-mixed"]):
    cli = argparse.ArgumentParser(prog="lispect emacs " + sys.argv[1])
    cli.add_argument("work", type=Path)
    cli.add_argument("jobs", type=int, nargs="?", default=6)
    if sys.argv[1] == "retry":
        cli.add_argument("--plan", action="store_true", help="inspect pending ELN inputs without executing tools")
    a = cli.parse_args(sys.argv[2:])
    if not 1 <= a.jobs <= 64:
        cli.error("jobs must be 1..64")
    try:
        if sys.argv[1] == "retry":
            finish(a.work.resolve(), a.jobs, plan=a.plan)
        else:
            check_mixed(a.work.resolve(), a.jobs)
    except (ValueError, OSError) as exc:
        cli.error(str(exc))
elif __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("mode", choices=["export", "rebuild", "native"])
    cli.add_argument("source", type=Path)
    cli.add_argument("destination", type=Path)
    cli.add_argument("jobs", nargs="?", default=6, type=int)
    a = cli.parse_args()
    if not 1 <= a.jobs <= 64:
        cli.error("jobs must be 1..64")
    required = ["lispect-unit"]
    if a.mode == "native":
        required.append("lispect-core")
    if a.mode == "rebuild":
        required.extend(["lispect-core", "lispect-emacs"])
    if not all((BIN / name).is_file() for name in required):
        cli.error("build the Lispect tools first with make emacs-core emacs-module")
    if a.mode == "export":
        export(a.source.resolve(), a.destination.resolve(), a.jobs)
    else:
        try:
            rebuild(a.source.resolve(), a.destination.resolve(), a.jobs, native_only=a.mode == "native")
        except (ValueError, OSError) as exc:
            cli.error(str(exc))
