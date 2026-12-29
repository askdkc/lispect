"""Export configured Lispect inputs and rebuild a Darwin Emacs without a C checkout."""
from collections import Counter, defaultdict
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
BIN = ROOT / "target/arm64"
IMPORT = runpy.run_path(str(ROOT / "tools/emacs-unit.py"))
REBUILD = runpy.run_path(str(ROOT / "tools/emacs-rebuild.py"))
PLAN = runpy.run_path(str(ROOT / "tools/emacs-plan.py"))
PROGRAMS = {
    "emacsclient": "bin", "etags": "bin", "ebrowse": "bin",
    "movemail": "libexec", "hexl": "libexec",
    "make-fingerprint": None, "make-docfile": None,
}
PORTS = ["lispect-port.o", "lispect-posix.o", "lispect-sort.o", "lispect-primitives.o"]
FORMAT = "lispect-emacs-arm64-1"


def run(*cmd, **opts):
    subprocess.run(cmd, check=True, **opts)


def configured(directory, expression):
    # Ask the configured makefile for its platform-specific settings
    # without running any of its compilation recipes.
    recipe = 'lp-export:\n\t@echo ' + expression + '\n'
    return shlex.split(subprocess.check_output(
        ['make', '-sf', 'Makefile', '-f', '-', 'lp-export', 'DEPFLAGS='],
        text=True, input=recipe, cwd=directory))


def write_names(dest, names):
    (dest / "objects.txt").write_text("".join(n + "\n" for n in names))
    REBUILD["objects"](dest)


def export(work, kit, jobs):
    tree = work / "src"
    source = tree / "src"
    resources = work / "Lispect.app/Contents"
    core = kit / "core"
    names = REBUILD['objects'](work / "units")
    if configured(source, "$(ALLOBJS)") != names + PORTS:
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
    members = configured(lib, "$(libgnu_a_OBJECTS)")
    # ar stores each member under its basename, including malloc/*.o.
    groups = [
        (lib, "gnu", members, configured(lib, "$(CPPFLAGS) $(ALL_CFLAGS)")),
        (helpers, "helpers", [n + ".o" for n in [*PROGRAMS, "pop"]],
         configured(helpers, "$(CPP_CFLAGS)")),
        (source, "core", sorted(relocating), configured(source, "$(CPPFLAGS) $(ALL_CFLAGS)")),
    ]
    with tempfile.TemporaryDirectory(dir=kit) as tmp:
        temp = Path(tmp)
        # The dump loader ignores EMACSLOADPATH. Resolve the staging lisp
        # directory relative to the dump process instead of the old tree.
        header = (source / "epaths.h").read_text()
        header, count = re.subn(r'^#define PATH_DUMPLOADSEARCH ".*"$',
                                '#define PATH_DUMPLOADSEARCH "../lisp"', header, flags=re.M)
        if count != 1:
            raise ValueError("unknown dump load path")
        (temp / "epaths.h").write_text(header)
        tasks = []
        for directory, group, objects, flags in groups:
            if group != "core":
                (kit / group).mkdir()
                write_names(kit / group, [Path(n).name for n in objects])
            for obj in objects:
                tasks.append((directory, group, Path(obj).with_suffix(".c"), flags))

        def convert(task):
            directory, group, path, flags = task
            ir = temp / (path.stem + ".ll")
            extra = ["-I" + tmp] if group == "core" else []
            run("clang", "-std=gnu23", *extra, *flags, "-g0", "-S", "-emit-llvm",
                "-fno-discard-value-names", path, "-o", ir, cwd=directory)
            if group == "core" and str(tree / "lisp") in ir.read_text():
                raise ValueError(f"unrelocated load path in {path}")
            IMPORT["translate"](str(BIN / "lispect-unit"), ir)
            for suffix in (".lisp", ".tsv"):
                ir.with_suffix(suffix).rename(kit / group / (path.stem + suffix))
        with ThreadPoolExecutor(max_workers=jobs) as pool:
            list(pool.map(convert, tasks))

    flags = configured(source, "$(TEMACS_LDFLAGS) $(LDFLAGS) $(LIBES)")
    (kit / "kit.json").write_text(json.dumps({"format": FORMAT, "link": flags}, indent=2) + "\n")
    print(f"Exported {len(names)} core and {len(members)} library units plus {len(PROGRAMS)+1} helper units")


def port_jobs(kit, work):
    tool = BIN / "lispect-core"
    job = REBUILD["Job"]
    for name, op, out in [("core", "assembly", "core"), ("posix", "posix-assembly", "lispect-posix"),
                          (None, "emacs-base", "lispect-port")]:
        inputs = [kit / (name + ".lisp")] if name else []
        cmd = [tool, op, inputs[0] if inputs else "-"]
        yield job(work / (out + ".o"), work / (out + ".s"), inputs,
                  lambda cmd=cmd: subprocess.check_output(cmd, stderr=subprocess.PIPE),
                  ["as", "-arch", "arm64"])
    emacs = ROOT / "emacs"
    for op, sources, leaves, obj in [
            ("sort-ir", [emacs / "timsort.lisp"], ["sort"], "lispect-sort"),
            ("defun-ir", [emacs / "primitives.lisp", kit / "primitives.lisp", emacs / "closure.lisp"],
             ["defun", "closure"], "lispect-primitives")]:
        abi = [emacs / (leaf + "-abi.lisp") for leaf in leaves]

        def lower(op=op, sources=sources, abi=abi, obj=obj):
            data = b"\n".join(p.read_bytes() for p in sources)
            body = subprocess.check_output([tool, op, "-"], input=data, stderr=subprocess.PIPE)
            # Lower leaves together so the module has one bounds runtime.
            source = work / (obj + "-abi.lisp")
            REBUILD["save"](source, b"\n".join(p.read_bytes() for p in abi))
            return body + subprocess.check_output([BIN / "lispect-unit", source], stderr=subprocess.PIPE)

        yield job(work / (obj + ".o"), work / (obj + ".ll"), sources + abi, lower,
                  ["clang", "-arch", "arm64", "-O3", "-Wno-override-module", "-Xclang",
                   "-llvm-verify-each", "-x", "ir", "-c"])


def link(dest, flags):
    build = dest / "build"
    core = build / "core"
    archive = build / 'libgnu.a'
    run('ar', 'rcs', archive, *REBUILD['objects'](build / 'gnu'), cwd=build / 'gnu')
    for prog, subdir in PROGRAMS.items():
        folder = dest / "Lispect.app/Contents/MacOS" / subdir if subdir else build
        folder.mkdir(parents=True, exist_ok=True)
        objs = [prog + '.o'] + (['pop.o'] if prog == 'movemail' else [])
        run('clang', '-arch', 'arm64', *objs, archive, '-o', folder / prog, cwd=build / 'helpers')
    run("clang", "-arch", "arm64", "-O2", "-o", "temacs", "core.o",
        *REBUILD["objects"](core), *PORTS, archive, *flags,
        "-Wl,-map,../link.map", cwd=core)
    run(build / 'make-fingerprint', 'temacs', cwd=core)
    run('codesign', '--force', '--sign', '-', 'temacs', cwd=core)


def byte_compile(kit, dest, jobs, env):
    build = dest / "build"
    lisp = build / "lisp"
    boot = build / "core/bootstrap-emacs"
    shutil.copy2(build / "core/temacs", boot)
    with (build / "bootstrap.log").open("wb") as log:
        run("./temacs", "-batch", "-l", "loadup", "--temacs=pbootstrap",
            "--bin-dest", str(boot.parent) + "/", "--eln-dest", str(build) + "/",
            cwd=boot.parent, stdout=log, stderr=subprocess.STDOUT, env=env)
    files = (kit / "bytecode.txt").read_text().splitlines()
    for name in files:
        path = Path(name)
        if (path.is_absolute() or '..' in path.parts or path.suffix != ".el"
                or not (lisp / path).is_file()):
            raise ValueError(f"invalid byte compiler input: {name}")
    first = [f"emacs-lisp/{n}.el" for n in ("macroexp", "cconv", "byte-opt", "bytecomp")]
    rest = [name for name in files if name not in first]
    logs = build / "byte-compile"
    logs.mkdir()
    sites = build / "sites"
    sites.mkdir()
    # Match the bootstrap dependency order. Use clean processes for
    # batches so that file-local changes do not leak across the tree.
    def batch(task, bootstrap=False):
        index, names = task
        label = f"{index:04}"
        logfile = logs / (label + (".bootstrap.log" if bootstrap else ".log"))
        capture = [] if bootstrap else ["-l", ROOT / "emacs/library-capture.el"]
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
                         LISPECT_REPLAY=str(output) if replay else "",
                         LISPECT_SITES=str(sites / f"{label}.tsv")))
        if replay and output.read_bytes() != (lisp / (names[0] + "c")).read_bytes():
            raise ValueError(f"bootstrap replay differs for {names[0]}")
    for index, name in enumerate(first):
        batch((index, [name]), bootstrap=True)
    batches = [[name] for name in first] + [rest[i:i+10] for i in range(0, len(rest), 10)]
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        list(pool.map(batch, enumerate(batches)))
    for name in files:
        path = Path(name).with_suffix(".elc")
        shutil.copy2(lisp / path, dest / "Lispect.app/Contents/Resources/lisp" / path)
    print(f"Bootstrapped {len(files)} Elisp bytecode files", flush=True)


def extract(build, source, destination):
    picker = build / (destination.stem + "-pick.lisp")
    module = (BIN / "emacs-module.lisp").read_text().splitlines(keepends=True)
    picker.write_text("".join(module[:-1]) + (ROOT / source).read_text())
    with destination.open("xb") as out:
        run(BIN / "lispect", "run", picker, build, stdout=out)


def capture_sites(build, *, providers=None, provider_tree=None):
    grouped = {}
    copies = []
    for batch in sorted((build / "sites").glob("*.tsv")):
        for line in batch.read_text().split("\n"):
            if not line:
                continue
            name, sym, start, size, digest, signature, form = line.split("\t", 6)
            path = Path(name)
            if path.is_absolute() or ".." in path.parts or path.suffix != ".el":
                raise ValueError(f"invalid library path {name}")
            record = (int(start), int(size), digest, sym, signature, form)
            if form.startswith("@copy "):
                copies.append((name, record))
            else:
                grouped.setdefault(name, []).append(record)
    # Resolve only direct copies after every parallel batch has finished.
    # A partial audit can use providers from the original bootstrap tree.
    resolved = []
    for name, record in copies:
        _, digest, source = record[-1].split(" ", 2)
        if source in grouped:
            rows = grouped[source]
            tree = build / "lisp"
        else:
            rows = (providers or {}).get(source, [])
            tree = provider_tree
        matches = [row for row in rows if row[2] == digest and row[3:5] == record[3:5]]
        if source == name or len(matches) != 1 or tree is None:
            raise ValueError(f"Missing or ambiguous provider for {name} {record[3]} from {source}")
        raw = (tree / (source + "c")).read_bytes()
        form = verified_site(raw, source, matches[0])
        resolved.append((name, (*record[:-1], form)))
    for name, record in resolved:
        grouped.setdefault(name, []).append(record)
    return grouped


def preload_candidates(build):
    candidates = []
    with (build / "candidates.tsv").open("w") as out:
        for name, records in sorted(capture_sites(build).items()):
            counts = {}
            for _, _, _, sym, _, _ in records:
                counts[sym] = counts.get(sym, 0) + 1
            for record in records:
                sym, signature = record[3:5]
                if counts[sym] == 1:
                    out.write(f"{len(candidates)}\t{name}\t{sym}\t{signature}\n")
                    candidates.append((name, record))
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


def inline_definition(build, name, record):
    # Check both the declaration and byte-compiler optimizer on the provider.
    symbol = re.escape(record[3].encode())
    source = (build / "lisp" / name).read_bytes()
    if not re.search(rb"^\(defsubst\s+" + symbol + rb"\s", source, re.M):
        return None
    data = (build / "lisp" / (name + "c")).read_bytes()
    if not re.search(rb"\[function-put " + symbol +
                     rb" [^]\n]*put byte-optimizer byte-compile-inline-expand(?= |\])", data):
        return None
    return verified_site(data, name, record)


def library_inlines(build, grouped, name, forms, data):
    # Only resolve explicit compile-time imports. If the symbol survives
    # anywhere in the bytecode, preserve the ordinary runtime lookup.
    source = (build / "lisp" / name).read_bytes()
    imports = set(re.findall(rb"^\(eval-when-compile\s+\(require\s+'([\w-]+)\)\)", source, re.M))
    if not imports:
        return []
    calls = set(re.findall(r"\(([^()\s]+)", "\n".join(forms)))
    helpers = {}
    for provider, records in grouped.items():
        feature = provider.rsplit("/", 1)[-1][:-3].encode()
        if feature not in imports or provider == name:
            continue
        for record in records:
            sym = record[3]
            if sym not in calls or sym.encode() in data:
                continue
            form = inline_definition(build, provider, record)
            if not form:
                continue
            if sym in helpers:
                raise ValueError(f"ambiguous inline {sym} in {name}")
            helpers[sym] = form
    return [helpers[sym] for sym in sorted(helpers)]


def preload_inlines(build, candidates, definitions):
    calls = set(re.findall(r"\(([^()\s]+)", "\n".join(definitions)))
    helpers = {}
    for index in (build / "unbound.txt").read_text().splitlines():
        name, record = candidates[int(index)]
        sym = record[3]
        if sym not in calls:
            continue
        form = inline_definition(build, name, record)
        if not form:
            continue
        if sym in helpers:
            raise ValueError(f"ambiguous preload inline {sym}")
        helpers[sym] = form
    path = build / "inline.el"
    path.write_text("".join(helpers[sym] + "\n" for sym in sorted(helpers)))
    return path


def append_captured(build, candidates, source):
    data = {}
    with source.open("a") as forms, (build / "selected.sexp").open("a") as selected:
        for line in (build / "captured.tsv").read_text().split("\n"):
            if not line:
                continue
            index, row = line.split("\t", 1)
            name, record = candidates[int(index)]
            if name not in data:
                data[name] = (build / "lisp" / (name + "c")).read_bytes()
            forms.write(verified_site(data[name], name, record) + "\n")
            selected.write(row + "\n")


def prepare_runtime(build, env):
    """Compile the loader through the same verified capture pipeline."""
    source = build / "library-loader.el"
    shutil.copy2(ROOT / "emacs/library-loader.el", source)
    with tempfile.TemporaryDirectory(dir=build) as tmp:
        work = Path(tmp)
        sites = work / "sites"
        sites.mkdir()
        copy = work / source.name
        shutil.copy2(source, copy)
        run(build / "core/bootstrap-emacs", "-Q", "--batch", "--eval",
            "(setq native-comp-jit-compilation nil)", "-l", ROOT / "emacs/library-capture.el",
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
        out.write("  (lispect--bind-inlines))\n")


def prepare_preloads(build, env):
    # Loading a real native unit during pdump also lets Emacs relocate
    # the system ELN directory against the installed binary at startup.
    boot = build / "core/bootstrap-emacs"
    version = subprocess.check_output([boot, "-Q", "--batch", "--eval",
                                       "(princ comp-native-version-dir)"], text=True,
                                      env=dict(env, EMACSLOADPATH=str(build / "lisp"))).strip()
    if not re.fullmatch(r"[0-9_]+-[0-9a-f]+", version):
        raise ValueError(f"unexpected native version {version!r}")
    path = Path("native-lisp", version, "preloaded")
    probe_env = dict(env, EMACSLOADPATH=str(build / "lisp"))
    run(boot, "-Q", "--batch", "-l", ROOT / "emacs/preload.el", build, env=probe_env)
    # The bootstrap interpreter loads extra libraries for macro expansion.
    # Replay the final bytecode startup up to site-load to identify which
    # definitions are actually present, with their owner and arity.
    candidates = preload_candidates(build)
    hook = build / "lisp/site-load.el"
    with hook.open("xb") as out:
        out.write((ROOT / "emacs/preload-check.el").read_bytes())
    with (build / "selection.log").open("wb") as log:
        run("./temacs", "-batch", "-l", "loadup", "--temacs=pdump",
            "--bin-dest", str(boot.parent) + "/", "--eln-dest", str(build) + "/",
            cwd=boot.parent, stdout=log, stderr=subprocess.STDOUT, env=env)
    hook.unlink()
    source = build / "selected.el"
    extract(build, "emacs/preload.lisp", source)
    append_captured(build, candidates, source)
    # Each form is printed with literal newlines escaped by preload.el.
    definitions = source.read_text().removesuffix("\n").split("\n")
    if len(definitions) != len((build / "selected.sexp").read_text().splitlines()):
        raise ValueError("preload selection count mismatch")

    preload_inlines(build, candidates, definitions)
    units = []
    for start in range(0, len(definitions), 100):
        chunk = definitions[start:start+100]
        unit = f"lispect-preload-{start//100:03d}"
        source = build / (unit + ".el")
        source.write_text(";;; -*- lexical-binding: t; -*-\n" + "\n".join(chunk) + "\n")
        units.append(path / (unit + ".eln"))
    prepare_runtime(build, env)
    write_site_load(build, path, units)
    print(f"Prepared {len(definitions)} preload definitions", flush=True)
    return version


def inline_record(name, number, slot, raw):
    # The reader resolves #$ within the compiled object against the original
    # .elc file. This includes documentation on nested anonymous functions.
    owner = json.dumps(name + "c", ensure_ascii=False)
    return f"{owner} ({number} {slot} ".encode() + raw.strip()[1:] + b"\n"


def complete_libraries(build, grouped, preloaded):
    """Retry missing on-demand sites after all bytecode providers exist."""
    tree = build / "lisp"
    boot = build / "core/bootstrap-emacs"
    env = dict(build_environment(build), EMACSLOADPATH=str(tree), LISPECT_TREE=str(tree))
    report = build / "unconverted.tsv"
    run(boot, "-Q", "--batch", "-l", ROOT / "tools/emacs-inventory.el", tree,
        build / "selected.sexp", report, cwd=tree, env=env)
    expected = defaultdict(Counter)
    for line in report.read_text().splitlines():
        kind, name, symbol = line.split("\t")
        if kind in ("bytecode", "macro"):
            expected[name][symbol, kind] += 1

    def census(records):
        return Counter((r[3], "macro" if r[4].endswith(" macro)") else "bytecode")
                       for r in records)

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
                "-l", ROOT / "emacs/library-capture.el", "-f", "batch-byte-compile",
                tree / name, cwd=tree, env=dict(env, LISPECT_SITES=str(records),
                                               LISPECT_REPLAY=str(replay)))
            rows = capture_sites(work, providers=grouped, provider_tree=tree).get(name, [])
            if census(rows) != required:
                raise ValueError(f"Incomplete retry for {name}: {required - census(rows)}")
            raw = replay.read_bytes()
            for row in rows:
                verified_site(raw, name, row)
            batches = [path for path in (build / "sites").glob("*.tsv")
                       if any(line.startswith(name + "\t") for line in path.read_text().split("\n"))]
            if len(batches) > 1:
                raise ValueError(f"Multiple capture batches for {name}")
            batch = batches[0] if batches else build / "sites" / ("retry-" + hashlib.sha256(
                name.encode()).hexdigest() + ".tsv")
            kept = [line for line in batch.read_text().split("\n")
                    if line and not line.startswith(name + "\t")] if batches else []
            PLAN["save"](batch, "".join(line + "\n" for line in kept) + records.read_text())
            replay.replace(tree / (name + "c"))
            grouped[name] = rows
            print(f"Recovered {sum(missing.values())} sites in {name}", flush=True)


def prepare_libraries(build, stage):
    """Replace exactly the bytecode definitions recorded by the compiler."""
    preloaded = set((build / "preloaded.txt").read_text().splitlines())
    if "subr.el" not in preloaded:
        raise ValueError("missing preloaded library census")
    # A preloaded file can define a temporary macro or a function later
    # replaced by a different file. Keep that site native on explicit
    # reload without installing it over the final dumped binding.
    selected = {(owner, symbol) for rows in PLAN["preload_units"](build).values()
                for owner, symbol, _ in rows}
    grouped = {}
    for name, records in capture_sites(build).items():
        if name in preloaded:
            records = [row for row in records if (name, row[3]) not in selected]
        if records:
            grouped[name] = records
    complete_libraries(build, grouped, preloaded)
    sources = build / "libraries"
    sources.mkdir()
    output = stage / "lispect"
    output.mkdir(parents=True)
    patches = build / "library-patches"
    patches.mkdir()
    count, changed, manifest = 0, 0, []
    templates = bytearray()
    # Bound the size of top_level_run and its relocation pool. A large
    # library may span multiple ELNs, each registered at its own first use.
    limit = 100
    for name, records in sorted(grouped.items()):
        original = (build / "lisp" / (name + "c")).read_bytes()
        data = bytearray(original)
        inline_names = set(re.findall(
            rb"\[function-put ([^ ]+) [^]\n]*put byte-optimizer byte-compile-inline-expand(?= |\])",
            original))
        last = 0
        accepted = []
        for record in sorted(records):
            start, size, _, sym, signature, _ = record
            if start < last:
                raise ValueError(f"overlapping definition for {name} {sym} at {start}")
            form = verified_site(data, name, record)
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
            data[start:last] = stub.ljust(size)
            manifest.append(f"{name}\t{sym}\t{number}\t{slot}\t{start}\t{size}\t{signature}\n")
        for start in range(0, len(accepted), limit):
            forms = accepted[start:start+limit]
            source = sources / f"lib-{count}.el"
            source.write_text(";;; -*- lexical-binding: t; -*-\n" + "\n".join(forms) + "\n")
            helpers = library_inlines(build, grouped, name, forms, original)
            if helpers:
                private = source.with_suffix(".inline.el")
                private.write_text("\n".join(helpers) + "\n")
            count += 1
        if accepted:
            patch = patches / (name + "c")
            patch.parent.mkdir(parents=True, exist_ok=True)
            patch.write_bytes(data)
            changed += 1
    (output / "inline.dat").write_bytes(templates)
    (build / "libraries.tsv").write_text("".join(manifest))
    print(f"Prepared {len(manifest)} definitions in {count} units for {changed} libraries", flush=True)


def dump(kit, dest, jobs):
    build = dest / 'build'
    app = dest / "Lispect.app"
    contents = app / "Contents"
    (contents / "Frameworks").mkdir(exist_ok=True)
    (build / "etc").symlink_to(contents / "Resources/etc")
    # During dump the compression handler cannot yet be autoloaded.
    # Expand sources in an isolated tree, keeping bytecode newer.
    staging = build / "lisp"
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
    env = build_environment(build)
    byte_compile(kit, dest, jobs, env)
    version = prepare_preloads(build, env)
    prepare_libraries(build, build / "staged")
    (build / "strict.pending").write_text(version)
    finish(dest, jobs)


def build_environment(build):
    env = {k: v for k, v in os.environ.items() if not k.startswith("EMACS")}
    env.update(LC_ALL="C", HOME=str(build / "home"), EMACSDATA=str(build / "etc"),
               EMACSDOC=str(build / "etc"), EMACSPATH=str(build / "core"))
    return env


def finish(dest, jobs):
    build = dest / "build"
    pending = build / "strict.pending"
    if not pending.is_file():
        raise ValueError("No pending strict compilation in this work directory")
    version = pending.read_text()
    if not re.fullmatch(r"[0-9_]+-[0-9a-f]+", version):
        raise ValueError("Invalid pending native ABI")
    app = dest / "Lispect.app"
    contents = app / "Contents"
    lib = contents / "Resources/lisp"
    bin_dir = contents / "MacOS"
    frameworks = contents / "Frameworks"
    path = Path("native-lisp", version)
    stage = build / "staged"
    env = build_environment(build)
    if (bin_dir / "Emacs").exists() or (frameworks / path).exists():
        raise ValueError("Will not replace a published build")
    PLAN["compile_units"](build, stage, jobs, env)
    # No bundle changes until every captured unit is ready.
    pending.rename(build / "strict.complete")
    shutil.copytree(stage / "preloaded", build / path / "preloaded")
    (frameworks / path).parent.mkdir(parents=True, exist_ok=True)
    stage.rename(frameworks / path)
    shutil.copy2(build / "site-load.el", build / "lisp/site-load.el")
    shutil.copy2(build / "core/temacs", build / "core/emacs")
    with (build / "dump.log").open("wb") as log:
        run("./temacs", "-batch", "-l", "loadup", "--temacs=pdump",
            "--bin-dest", str(bin_dir) + "/", "--eln-dest", str(frameworks) + "/",
            cwd=build / "core", stdout=log, stderr=subprocess.STDOUT, env=env)
    # This hook is for loadup only and is not part of the Elisp tree.
    (build / "lisp/site-load.el").unlink()
    shutil.copy2(build / "core/temacs", bin_dir / "Emacs")
    shutil.copy2(build / "core/emacs.pdmp", bin_dir / "libexec/Emacs.pdmp")
    shutil.copytree(build / "library-patches", lib, dirs_exist_ok=True)
    run("codesign", "--force", "--deep", "--sign", "-", app)
    verify_bundle(dest, jobs, version)


def verify_bundle(dest, jobs, version):
    """Audit the signed bundle separately from the unsigned link cache."""
    build = dest / "build"
    app = dest / "Lispect.app"
    bin_dir = app / "Contents/MacOS"
    lib = app / "Contents/Resources/lisp"
    units = app / "Contents/Frameworks/native-lisp" / version / "preloaded"
    run("codesign", "--verify", "--deep", "--strict", app)
    run(bin_dir / "Emacs", "-Q", "--batch", "-l", ROOT / "tests/emacs-preload.el", units,
        build / "selected.sexp")
    run(bin_dir / "Emacs", "-Q", "--batch", "-l", ROOT / "tools/emacs-inventory.el",
        lib, build / "selected.sexp", build / "definitions.tsv")

    exe = dest / "Lispect.app/Contents/MacOS/Emacs"
    editor = dest / "editor"
    editor.mkdir()
    # Extract commands again from the rebuilt tree so the ELN reflects
    # the sources in the kit, including any local edits.
    extract(dest / "build", "bench/emacs/editor.lisp", editor / "commands.el")
    run(BIN / "lispect-emacs", "eln-strict", editor / "commands.el", editor / "commands.eln",
        "--emacs=" + str(exe))
    run(exe, "-Q", "--batch", "-l", ROOT / "tests/emacs-editor.el",
        env=dict(os.environ, LISPECT_EDITOR_ELN=str(editor / "commands.eln")))
    # Keep mixed ELNs separate from the load path. Only the strict
    # units have been checked for startup and interactive installation.
    run(sys.executable, ROOT / "tools/emacs-tree.py", BIN / "lispect-emacs",
        exe, dest / "build/lisp", dest / "eln", str(jobs), "1")
    print(f"Rebuilt {exe}")


def rebuild(kit, dest, jobs, *, native_only=False):
    config = json.loads((kit / 'kit.json').read_text())
    if config["format"] != FORMAT:
        raise ValueError("incompatible Emacs kit")
    for path in kit.rglob("*"):
        if path.is_symlink() or path.suffix in {".c", ".m", ".o", ".a", ".ll", ".pdmp", ".elc", ".eln"}:
            raise ValueError(f"unexpected build input: {path}")
    if kit in dest.parents:
        raise ValueError("use a separate destination")
    with REBUILD["prepare"](dest, kit) as marker:
        build = dest / "build"
        tasks = []
        groups = ("core", "gnu", "helpers")
        for group in groups:
            edge = ROOT / "emacs/closure-dispatch.lisp" if group == "core" else None
            tasks.extend(REBUILD["unit_jobs"](BIN / "lispect-unit", kit / group, build / group, edge))
        tasks.extend(port_jobs(kit, build / "core"))
        REBUILD["run_jobs"](build, tasks, jobs, [BIN / "lispect-unit", BIN / "lispect-core", Path(__file__)])
        if (any(REBUILD["objects"](kit / g) != REBUILD["objects"](build / g) for g in groups)
                or json.loads((kit / "kit.json").read_text()) != config):
            raise ValueError("native build manifest changed during compilation")
        if native_only:
            return
        marker.rename(dest / "native.complete")
    shutil.copytree(kit / "Contents", dest / "Lispect.app/Contents")
    link(dest, config["link"])
    dump(kit, dest, jobs)


if __name__ == '__main__' and sys.argv[1:2] == ["retry"]:
    cli = argparse.ArgumentParser(prog="lispect emacs retry")
    cli.add_argument("work", type=Path)
    cli.add_argument("jobs", type=int, nargs="?", default=6)
    a = cli.parse_args(sys.argv[2:])
    try:
        finish(a.work.resolve(), a.jobs)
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
        required.extend(["lispect", "lispect-core", "lispect-emacs", "emacs-module.lisp"])
    if not all((BIN / name).is_file() for name in required):
        cli.error("build the Lispect tools first with make emacs-core emacs-module")
    if a.mode == "export":
        export(a.source.resolve(), a.destination.resolve(), a.jobs)
    else:
        try:
            rebuild(a.source.resolve(), a.destination.resolve(), a.jobs, native_only=a.mode == "native")
        except (ValueError, OSError) as exc:
            cli.error(str(exc))
