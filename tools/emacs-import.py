"""Import a configured NS source tree into Lispect modules without building Emacs."""
from concurrent.futures import ThreadPoolExecutor, wait
from contextlib import contextmanager
import fcntl
import shlex
import json
import gzip
from hashlib import sha256
from io import BytesIO
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
KIT = runpy.run_path(str(ROOT / "tools/emacs-kit.py"))
BIN = KIT["BIN"]
CORE = BIN / "lispect-core"
UNIT = BIN / "lispect-unit"
ELISP = BIN / "lispect-emacs"
REBUILD = KIT["REBUILD"]
CONFIGURE = ("--with-ns", "--enable-ns-self-contained", "--with-native-compilation=yes",
             "--with-tree-sitter", "--with-gnutls", "--without-mailutils", "CFLAGS=-O2")
CONFIGURE_ENV = {"CPPFLAGS": "-I/opt/homebrew/include",
                 "LDFLAGS": "-L/opt/homebrew/lib -L/opt/homebrew/lib/gcc/current"}


def capture(*cmd, cwd=ROOT, data=None):
    return subprocess.check_output(cmd, input=data, cwd=cwd)


class NativeImportError(ValueError):
    """Only this failure occurs before resource publication and can resume."""


def dependency_paths(folder, text):
    # Clang emits one make rule (-MT lispect), including SDK headers.
    # Reject unsupported escapes, phony targets and incomplete output.
    rule = text.replace("\\\n", " ").strip()
    if not rule.startswith("lispect: ") or "\n" in rule or "$" in rule:
        raise ValueError("Invalid Clang dependency rule")
    paths = shlex.split(rule[len("lispect: "):])
    if not paths:
        raise ValueError("Empty Clang dependency rule")
    return [folder / path for path in paths]


def dependency_key(tree, files):
    # Compute this only after a failed conversion. A normal import pays
    # no per-unit rehash of shared headers. The private tree, including
    # local headers, is covered separately by its full content digest.
    external = set()
    for path in files:
        folder = tree / path.parent.name
        for item in dependency_paths(folder, path.read_text()):
            normalized = Path(os.path.normpath(item))
            if not normalized.is_relative_to(tree):
                external.add(normalized)
    rows = []
    for path in sorted(external):
        target = path.resolve(strict=True)
        before = target.stat()
        digest = REBUILD["digest"](target)
        if target != path.resolve(strict=True) or before.st_ctime_ns != target.stat().st_ctime_ns:
            raise ValueError(f"Dependency changed during validation: {path}")
        rows.append((str(path), str(target), digest))
    return REBUILD["key"](rows)


def cached_output(previous, output, report):
    return all(path.is_file() and not path.is_symlink() and REBUILD["digest"](path) == previous[field]
               for path, field in ((output, "program"), (report, "effects")))


SYMBOL = KIT["IMPORT"]["GLOBAL"]
FUNCTION_SYMBOL = re.compile(rf"^(define|declare) ([^@\n]*)({SYMBOL})\(", re.M)
DATA_SYMBOL = re.compile(rf"^({SYMBOL}) = ([^@\n]*?)(?:global|constant) ", re.M)


def module_symbols(ir):
    """Index checked definitions and external uses while the IR is in RAM."""
    defined, needed = set(), set()
    for kind, attrs, name in FUNCTION_SYMBOL.findall(ir):
        if kind == "declare":
            needed.add(name)
        elif not {"private", "internal"}.intersection(attrs.split()):
            defined.add(name)
    for name, attrs in DATA_SYMBOL.findall(ir):
        flags = set(attrs.split())
        if {"external", "extern_weak"}.intersection(flags):
            needed.add(name)
        elif not {"private", "internal"}.intersection(flags):
            defined.add(name)
    return {"defines": sorted(defined), "uses": sorted(needed)}


def bootstrap_members(library, helper):
    # Preserve all possible providers and archive order, including cycles.
    providers = {}
    for obj, symbols in library.items():
        for name in symbols["defines"]:
            providers.setdefault(name, []).append(obj)
    needed = set()
    queue = list(helper["uses"])
    while queue:
        for obj in providers.get(queue.pop(), ()):
            if obj not in needed:
                needed.add(obj)
                queue.extend(library[obj]["uses"])
    return [obj for obj in library if obj in needed]


def native_unit(task, build=None, version=None, previous=None, deps=None, restored=False):
    folder, source, output, flags, marks = task
    options = ["-Xclang", "-disable-llvm-passes", "-Xclang", "-disable-lifetime-markers"] if marks else []
    report = output.with_suffix(".tsv")
    dependency = deps / (output.stem + ".d") if deps else None
    if (restored and previous and dependency and dependency.is_file()
            and cached_output(previous, output, report)):
        return previous, None, True
    if dependency:
        options.extend(["-MD", "-MF", dependency, "-MT", "lispect"])
    ir = capture("clang", "-std=gnu23", *flags, "-g0", "-S", "-emit-llvm", *options,
                 "-fno-discard-value-names", source, "-o", "-", cwd=folder)
    if output.parent.name == "core":
        KIT["check_load_path"](folder.parent, source, ir)
    if marks:
        mark, abi = marks
        merged = capture(UNIT, "--merge-heap-stream", str(len(ir)), str(len(mark)), data=ir + mark + abi)
        ir = capture("clang", "-O3", "-Xclang", "-llvm-verify-each", "-x", "ir",
                     "-S", "-emit-llvm", "-", "-o", "-", data=merged)
    # Compare the full configured input (headers, macros, layout, compiler
    # attributes and the heap adapter), never just the .c or .m timestamp.
    key = sha256(ir).hexdigest()
    if previous and previous["input"] == key and cached_output(previous, output, report):
        return previous, None, True
    encoded, effects, generated = KIT["IMPORT"]["import_native"](UNIT, ir, source)
    KIT["check_native_header"](BytesIO(encoded), output, source)
    REBUILD["save"](output, encoded)
    effects = effects.encode()
    REBUILD["save"](report, effects)
    record = {"input": key, "program": sha256(encoded).hexdigest(), "effects": sha256(effects).hexdigest()}
    if output.parent.name == "gnu" or output.name == "make-docfile.lisp":
        record["symbols"] = module_symbols(generated)
    seed = REBUILD["seed_checked"](build, version, output, encoded, generated) if build is not None else None
    return record, seed, False


def native_group(tree, kit, group, objects, jobs, settings, *, work, marks=None, build=None, retry=False,
                 generate=None, session=None):
    folder = tree / {"gnu": "lib", "helpers": "lib-src", "core": "src"}[group]
    dest = kit / group
    dest.mkdir(exist_ok=retry)
    names = [Path(obj).name for obj in objects]
    if retry and (dest / "objects.txt").is_file():
        if REBUILD["objects"](dest) != names:
            raise ValueError(f"Configured {group} members changed during retry")
    else:
        KIT["write_names"](dest, names)
    tasks = []
    for obj in objects:
        source, flags = KIT["unit_input"](group, obj, settings)
        tasks.append((folder, source, dest / Path(obj).with_suffix(".lisp").name,
                      flags, marks if obj == "alloc.o" else None))
    # Start large translation units early. The manifest retains link order.
    tasks.sort(key=lambda task: (folder / task[1]).stat().st_size, reverse=True)
    errors, seeds, records = [], {}, {}
    tools = [UNIT, CORE, Path(KIT["__file__"])]
    version = REBUILD["frontend_key"](tools)
    cache = work / f"import-{group}.json"
    stamp_source = REBUILD["digest"](Path(__file__))
    stamp = REBUILD["key"]([version, stamp_source])
    old = json.loads(cache.read_text()) if retry and cache.is_file() else {}
    prior = old.get("units", {}) if old.get("version") == stamp else {}
    if build is not None:
        (build / group).mkdir(parents=True, exist_ok=retry)
    deps = None
    if session is not None:
        deps = tree / ".lispect-deps" / folder.name
        deps.mkdir(parents=True, exist_ok=retry)
    reused = 0
    interrupted = None
    restored = bool(session and session.get("restored"))
    # A second interrupt can leave previously checked units in the queue.
    # Carry over only untouched entries from a validated configuration.
    untouched = dict(prior) if restored else {}
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        # Only data generation runs alongside the core. All C headers
        # (including macuvs.h) have already been finalized.
        futures = []

        def available():
            if interrupted is not None:
                raise InterruptedError("Import stopped")
            # Include queued and not-yet-submitted units in the budget.
            # Once a unit finishes, its slot cannot be needed again.
            remaining = len(tasks) - sum(f.done() for _, f in futures)
            return max(1, jobs - remaining)

        resources = pool.submit(generate, available) if generate else None
        try:
            for task in tasks:
                result = pool.submit(native_unit, task, build, version, prior.get(task[2].name), deps, restored)
                futures.append((task, result))
            wait([f for _, f in futures] + ([resources] if resources else []))
        except KeyboardInterrupt as exc:
            interrupted = exc
            pool.shutdown(wait=True, cancel_futures=True)
        # A large unit submitted first may still have been running when
        # later units finished. Collect every successful result independently.
        for task, result in futures:
            if result.cancelled():
                continue
            untouched.pop(task[2].name, None)
            try:
                record, seed, hit = result.result()
                records[task[2].name] = record
                reused += int(hit)
                if seed:
                    seeds[seed[0]] = seed[1]
            except KeyboardInterrupt as exc:
                interrupted = exc
            except (ValueError, OSError, subprocess.CalledProcessError) as exc:
                errors.append(f"{task[1]}: {exc}")
    if interrupted is not None:
        records.update(untouched)
    if REBUILD["frontend_key"](tools) != version or REBUILD["digest"](Path(__file__)) != stamp_source:
        raise ValueError("Lispect compiler changed during import")
    REBUILD["save"](cache, json.dumps({"version": stamp, "units": records}, sort_keys=True).encode())
    if seeds:
        state = build / "native.json"
        existing = json.loads(state.read_text()) if state.is_file() else {}
        for name, row in seeds.items():
            REBUILD["retain_backend"](row, existing.get(name, {}))
            existing[name] = row
        REBUILD["save"](state, json.dumps(existing, indent=2).encode())
    if resources is not None and session is not None:
        session["resources"] = not resources.cancelled() and resources.exception() is None
    if interrupted is not None:
        raise NativeImportError(f"Interrupted {group} import, retained {len(records)} units") from interrupted
    if resources is not None:
        try:
            resources.result()
        except (ValueError, OSError, subprocess.CalledProcessError) as exc:
            errors.append(f"Resource generation failed: {exc}")
    if errors:
        raise NativeImportError("Native import failed\n" + "\n".join(errors))
    print(f"Imported {len(tasks)-reused} {group} units, reused {reused} into {dest}", flush=True)
    symbols = {}
    if group in ("gnu", "helpers"):
        for name in names:
            entry = records[Path(name).with_suffix(".lisp").name]
            if "symbols" in entry:
                symbols[name] = entry["symbols"]
    return symbols


def doc_tool(kit, work, jobs, flags, members=None):
    # The only bootstrap executable needed to extract globals.h is itself
    # compiled from Lispect. Keep the exact same cache keys for the final link.
    dest = work / "compiled"
    dest.mkdir(exist_ok=True)
    (dest / "native.pending").write_text(str(kit.resolve()))
    build = dest / "build"
    tasks = []
    subset = set(members) if members is not None else None
    for group, selected in (("gnu", subset), ("helpers", {"make-docfile.o"})):
        tasks.extend(t for t in REBUILD["unit_jobs"](UNIT, kit / group, build / group)
                     if selected is None or t.obj.name in selected)
    verified = REBUILD["run_jobs"](build, tasks, jobs, [UNIT, CORE, Path(KIT["__file__"])], partial=True)
    _, tool = REBUILD["bootstrap_links"](build, flags, verified, members=members)
    return tool


def adapter_outputs(data, inputs):
    # Length framing lets Objective-C declarations and C strings contain
    # arbitrary tabs and line breaks. Validate the entire set before writing.
    expected = {*inputs, "primitives.lisp"}
    if len(expected) != len(inputs) + 1 or not all(re.fullmatch(r"[\w-]+\.[chm]", f) for f in inputs):
        raise ValueError("Invalid adapter file list")
    result = {}
    cursor = 0
    view = memoryview(data)
    while cursor < len(data):
        end = data.find(b"\n", cursor, cursor + 128)
        if end < 0:
            raise ValueError("Missing adapter header")
        name, _, length = data[cursor:end].partition(b"\t")
        name = name.decode("ascii")
        if name not in expected or name in result or not length.isdigit() or not 0 < len(length) <= 15:
            raise ValueError(f"Invalid adapter output: {name}")
        cursor = end + 1 + int(length)
        if cursor <= end + 1 or cursor > len(view):
            raise ValueError(f"Invalid adapter size: {name}")
        result[name] = view[end + 1:cursor]
    if expected != result.keys():
        raise ValueError(f"Missing adapters: {sorted(expected - result.keys())}")
    return result


def write_adapters(tool, src, host, kit, *, harness=False):
    inputs = re.search(r"^CORE_FILES = (.+)$", (ROOT / "Makefile").read_text(), re.M)[1].split()
    packet = capture(tool, "adapt-batch", src, *inputs)
    outputs = adapter_outputs(packet, inputs)
    for name, text in outputs.items():
        directory = kit if name == "primitives.lisp" else host
        target = "alloc-host.c" if harness and name == "alloc.c" else name
        REBUILD["save"](directory / target, text)
    if harness:
        # The C-only test harness also needs the unconnected heap control
        # program. The application consumes only the flow-marked version.
        REBUILD["save"](host / "alloc.c", capture(tool, "adapt", src, "alloc.c"))


def adapters(source, tree, kit, jobs, sdk):
    src, host = source / "src", tree / "src"
    headers = Path(sdk) / "System/Library/Frameworks/AppKit.framework/Headers"

    def translate():
        program = capture(CORE, "translate", src, headers)
        (kit / "core.lisp").write_bytes(program)
        (host / "lispect-core.h").write_bytes(capture(CORE, "header", "-", data=program))

    with ThreadPoolExecutor(max_workers=jobs) as pool:
        batch = pool.submit(write_adapters, CORE, src, host, kit)
        core = pool.submit(translate)
        posix = pool.submit(capture, CORE, "posix", src)
        font = pool.submit(capture, CORE, "font-lock", source / "lisp/font-lock.el")
        mark = pool.submit(capture, CORE, "mark-ir", "-")
        abi = pool.submit(capture, UNIT, ROOT / "emacs/mark-abi.lisp")
        batch.result()
        core.result()
        (kit / "posix.lisp").write_bytes(posix.result())
        (tree / "lisp/font-lock.el").write_bytes(font.result())
        return mark.result(), abi.result()


def generate_input(tree, boot, env, folder, goals, jobs=1, extra=b""):
    # NS Emacs locates Contents/Resources relative to its invocation path.
    # The generator symlink is outside the bundle, and unidata explicitly
    # unexports EMACSDATA, EMACSDOC, EMACSLOADPATH and EMACSPATH.
    executable = boot.resolve()
    if executable.parent.name == "MacOS" and executable.parent.parent.name == "Contents":
        if not re.fullmatch(r"[/\w .+-]+", str(executable)):
            raise ValueError("Unsafe bootstrap bundle path for Make")
        boot = executable
    if folder == "lisp":
        # loaddefs-generate--emacs-batch writes relative to lisp-directory,
        # which otherwise points back into the installed generator app.
        extra += b"""emacs += --eval '(setq lisp-directory default-directory source-directory (expand-file-name "../") data-directory (expand-file-name "../etc/"))'\n"""
    if folder == "doc/misc":
        # The manual executes Org code. Use the version being imported,
        # independent of the generator's preinstalled Org libraries.
        extra += b"emacs += -L ../../lisp/org\n"
        # cl-lib was dumped before the cl-extra autoloads existed. Load
        # the freshly generated index before interpreting Org's exporter.
        if boot == tree / "src/lispect-generator":
            extra += b"emacs += -l ../../lisp/emacs-lisp/cl-loaddefs.el\n"
    if folder == "admin/unidata":
        # The installed generator has no admin/unidata. Resolve its input
        # tables from the configured source copy after Emacs has started.
        extra += b"""emacs += --eval '(setq data-directory (expand-file-name "../../etc/"))'\n"""
        # Unicode tables serialize compiled accessors. Lazy docstrings in
        # those functions point into the disposable generator's .elc file.
        extra += (b"$(srcdir)/unidata-gen.elc: emacs += -l bytecomp "
                  b"--eval '(setq byte-compile-dynamic-docstrings nil)'\n")
    # Only request generated data. Remove an interrupted recipe's target
    # so that a subsequent make cannot treat a partial file as current.
    subprocess.run(["make", f"-j{jobs}", "-C", tree / folder, "-f", "Makefile", "-f", "-",
                    f"EMACS={boot}", "HAVE_NATIVE_COMP=no", *goals],
                   input=b".DELETE_ON_ERROR:\n" + extra, env=env, check=True)


# Run the data generators in upstream order alongside the core import.
# Only the independent manuals can use idle conversion workers.
# The two phony data recipes normally launch a nested make with PHONY_EXTRAS.
# Request those same file targets directly in our in-source configure tree.
RESOURCE_STEPS = (
    ("lisp", ("update-subdirs",)),
    ("leim", ("generate-ja-dic",)),
    ("lisp", ("autoloads",)),
    ("lisp", ("PHONY_EXTRAS=./cus-load.el", "./cus-load.el")),
    ("lisp", ("PHONY_EXTRAS=./finder-inf.el", "./finder-inf.el")),
    *((f"doc/{manual}", ("info",)) for manual in ("emacs", "lispintro", "lispref")),
    ("doc/misc", ("lp-install-info",)),
    ("", ("info-dir", "lp-site")),
)


def generate_resources(tree, boot, env, session, available=lambda: 1):
    # A saved cursor is usable only after check_snapshot verifies the
    # entire configured tree, including the products of prior steps.
    first = session.get("resource_step", 0)
    if type(first) is not int or not 0 <= first <= len(RESOURCE_STEPS):
        raise ValueError("Invalid resource checkpoint")
    for i in range(first, len(RESOURCE_STEPS)):
        budget = available()  # Also checks for cancellation between make invocations.
        folder, goals = RESOURCE_STEPS[i]
        extra, jobs = b"", 1
        if folder == "doc/misc":
            # Upstream 'info' also builds release-only manuals (efaq-w32).
            # Use the installed set, preserving Make's shared prerequisites.
            extra = b".PHONY: lp-install-info\nlp-install-info: $(INFO_INSTALL)\n"
            jobs = budget
        elif not folder:
            extra = b".PHONY: lp-site\nlp-site:\n\tsubdir=site-lisp && $(write_subdir)\n"
        generate_input(tree, boot, env, folder, goals, jobs=jobs, extra=extra)
        if goals == ("autoloads",):
            for name in ("loaddefs.el", "theme-loaddefs.el"):
                path = tree / "lisp" / name
                if path.is_symlink() or not path.is_file() or not path.stat().st_size:
                    raise ValueError(f"Missing generated autoloads: {path}")
        session["resource_step"] = i + 1


def resource_files(tree):
    """Yield input, installed resource name and compression for non-Elisp data."""
    yield tree / "src/emacs-module.h", Path("include/emacs-module.h"), False
    for path in ("COPYING", "README", "term/README"):
        rel = Path("lisp", path)
        yield tree / rel, rel, False
    for file in (tree / "info").iterdir():
        if file.name == "dir" or file.suffix in {".jpg", ".png"}:
            yield file, Path("info", file.name), False
        elif re.fullmatch(r"(?!efaq-w32\.info).+\.info(?:-\d+)?", file.name):
            yield file, Path("info", file.name + ".gz"), True
    for file in (tree / "doc/man").glob("*.1"):
        if file.name != "ChangeLog.1":
            yield file, Path("man/man1", file.name + ".gz"), True
    for file in (tree / "etc").rglob("*"):
        rel = file.relative_to(tree)
        if (not file.is_file() or file.suffix in {".el", ".elc", ".eln", ".o", ".orig"}
                or file.name.startswith(("ChangeLog", ".git", ".#", "#"))
                or file.name.endswith("~") or file.name in {".DS_Store", ".arch-inventory"}
                or ".git" in rel.parts
                or (rel.parent == Path("etc/refcards") and file.suffix in {".aux", ".dvi", ".log", ".in"})):
            continue
        if rel == Path("etc/publicsuffix.txt"):
            yield file, rel.with_suffix(".txt.gz"), True
        else:
            yield file, rel, False
    for file in (tree / "lisp").rglob("*"):
        if file.is_file() and file.suffix in {".map", ".dat", ".txt", ".gz"} and not file.name.endswith(".el.gz"):
            yield file, file.relative_to(tree), False


def elisp_sources(tree):
    return [path for directory in ("lisp", "etc")
            for path in sorted((tree / directory).rglob("*.el"))] + [tree / "site-lisp/subdirs.el"]


def check_unicode_source(path, content):
    if (path.parent == Path("lisp/international") and path.name.startswith("uni-")
            and b"unidata-gen.elc" in content and re.search(rb'unidata-gen\.elc" \. -?\d+\)', content)):
        raise ValueError(f"Unicode accessor refers to a temporary generator: {path}")


def byte_compile_source(content):
    return not re.search(rb"^;.*[^a-zA-Z]no-byte-compile: *t", content, re.M)


def resources(tree, kit):
    contents = kit / "Contents"
    shutil.copytree(tree / "nextstep/Cocoa/Emacs.base/Contents", contents)
    res = contents / "Resources"
    (res / "site-lisp").mkdir(exist_ok=True)
    directories = set()
    for file, name, compress in resource_files(tree):
        dst = res / name
        if dst.parent not in directories:
            dst.parent.mkdir(parents=True, exist_ok=True)
            directories.add(dst.parent)
        if compress:
            with file.open("rb") as src, dst.open("xb") as stream, gzip.GzipFile(filename="", fileobj=stream, mode="wb",
                                                        compresslevel=1, mtime=0) as out:
                shutil.copyfileobj(src, out)
        else:
            shutil.copy2(file, dst)
    if not (res / "info/dir").is_file() or not (res / "info/emacs.info.gz").is_file():
        raise ValueError("Missing Emacs Info manual or index")
    helpers = contents / "MacOS/libexec"
    helpers.mkdir(parents=True)
    shutil.copy2(tree / "lib-src/rcs2log", helpers)


def import_elisp(tree, kit, work, jobs, retry, config):
    paths = elisp_sources(tree)
    cache = work / "import-elisp.json"
    version = REBUILD["frontend_key"]([ELISP, Path(KIT["PLAN"]["__file__"]), Path(__file__)])
    old = json.loads(cache.read_text()) if retry and cache.is_file() else {}
    previous = old.get("modules", {}) if old.get("version") == version else {}
    records, failures, pending = {}, {}, []

    def output(path):
        return kit / "elisp" / path.with_suffix(".lisp")

    for inp in paths:
        path = inp.relative_to(tree)
        prior = previous.get(str(path))
        out = output(path)
        if (prior and not out.is_symlink() and out.is_file()
                and REBUILD["digest"](inp) == prior[0] and REBUILD["digest"](out) == prior[1]):
            records[str(path)] = prior
        else:
            pending.append(inp)

    def publish(inp, content, program):
        path = inp.relative_to(tree)
        check_unicode_source(path, content)
        out = output(path)
        out.parent.mkdir(parents=True, exist_ok=True)
        REBUILD["save"](out, program)
        records[str(path)] = [sha256(content).hexdigest(), sha256(program).hexdigest(),
                              path.parts[0] == "lisp" and byte_compile_source(content)]

    def failure(inp, detail):
        failures[str(inp.relative_to(tree))] = detail

    try:
        KIT["PLAN"]["translate_files"](pending, jobs, ELISP, "emit-lispect", publish, failure)
        if failures:
            raise ValueError("\n".join(f"{name}: {failures[name]}" for name in sorted(failures)))
        names = [str(p.relative_to(tree)) for p in paths]
        if len(records) != len(names) or set(names) != records.keys():
            raise ValueError("Incomplete Elisp translation")
        # The native kit may live on another volume. Publish by renaming
        # siblings, publishing the project descriptor last.
        with tempfile.TemporaryDirectory(dir=kit) as tmp:
            stage = Path(tmp)
            KIT["bundle_runtime"](stage)
            resources(tree, stage)
            (stage / "elisp.txt").write_text("".join(n + "\n" for n in names))
            compiled = sorted(Path(n).relative_to("lisp") for n in names if records[n][2])
            (stage / "bytecode.txt").write_text("".join(f"{n}\n" for n in compiled))
            moves = [(src, kit / src.name) for src in stage.iterdir()]
            (stage / "kit.json").write_text(json.dumps(config, indent=2) + "\n")
            moves.append((stage / "kit.json", kit / "kit.json"))
            if any(os.path.lexists(dst) for _, dst in moves):
                raise ValueError("Unexpected files in partial project")
            moved = []
            try:
                for src, dst in moves:
                    src.rename(dst)
                    moved.append((src, dst))
            except BaseException:
                for src, dst in reversed(moved):
                    dst.rename(src)
                raise
    except (ValueError, OSError, subprocess.CalledProcessError, KeyboardInterrupt) as exc:
        REBUILD["save"](cache, json.dumps({"version": version, "modules": records}, sort_keys=True).encode())
        if isinstance(exc, KeyboardInterrupt):
            raise NativeImportError(f"Interrupted Elisp import, retained {len(records)} modules") from exc
        raise NativeImportError(f"Elisp import failed: {exc}") from exc
    print(f"Imported {len(pending)} Elisp modules, reused {len(records)-len(pending)}", flush=True)


def import_environment(env):
    keys = ("SDKROOT", "DEVELOPER_DIR", "TOOLCHAINS", "PATH", "MACOSX_DEPLOYMENT_TARGET",
            "CPATH", "C_INCLUDE_PATH", "OBJC_INCLUDE_PATH", "CPLUS_INCLUDE_PATH",
            "LIBRARY_PATH", "CCC_OVERRIDE_OPTIONS", "SOURCE_DATE_EPOCH", "PKG_CONFIG_PATH",
            "CFLAGS", "OBJCFLAGS", "CC", "OBJC", "CONFIG_SITE", "MAKEFLAGS")
    return REBUILD["key"]({name: env.get(name) for name in keys})


def checkpoint_key(tree, work, env, session):
    fingerprint = runpy.run_path(str(ROOT / "tools/emacs-compile.py"))["fingerprint"]
    inputs = [tree, UNIT, CORE, ELISP]
    inputs.extend(work.glob("import-*.json"))
    if any(p.is_symlink() for p in inputs):
        raise ValueError("Redirected import inputs")
    return REBUILD["key"]([import_environment(env), session["settings"], session.get("native_sources"), session.get("stage"),
                            session.get("local_generator"), session.get("generator_stage"),
                            session.get("resources"), session.get("resource_step"), fingerprint(inputs),
                            dependency_key(tree, (tree / ".lispect-deps").glob("*/*.d"))])


def check_snapshot(work, snapshot, bootstrap, env):
    name = snapshot["name"]
    if not re.fullmatch(r"configure-[a-z0-9_]{8}", name):
        raise ValueError("Invalid configure directory")
    scratch = work / name
    tree = scratch / "src"
    boot = scratch / "generator-emacs"
    local = bootstrap is None
    if (scratch.is_symlink() or tree.is_symlink() or not tree.is_dir()
            or bool(snapshot.get("local_generator")) != local
            or sorted(p.name for p in scratch.iterdir()) != (["src"] if local else ["generator-emacs", "src"])
            or (not local and (not boot.is_symlink() or boot.resolve(strict=True) != bootstrap))
            or checkpoint_key(tree, work, env, snapshot) != snapshot["key"]):
        raise ValueError("Configuration, dependency or tool changed. Use a new work directory.")
    return tree


@contextmanager
def configured_tree(source, work, bootstrap, env, snapshot, jobs=1):
    # A failed native pass retains only the isolated clone it already used.
    # Keep its path stable: generated Makefiles contain absolute paths.
    if snapshot:
        tree = check_snapshot(work, snapshot, bootstrap, env)
        scratch = tree.parent
        session = dict(snapshot, restored=True)
    else:
        scratch = Path(tempfile.mkdtemp(dir=work, prefix="configure-"))
        tree = scratch / "src"
        session = {}
    keep = bool(snapshot)
    try:
        if not snapshot:
            subprocess.run(["cp", "-cR", source, tree], check=True)
            subprocess.run(["./autogen.sh"], cwd=tree, env=env, check=True)
            # Self-contained NS defines its own prefix. An explicit work
            # prefix would survive only in system-configuration-options.
            subprocess.run(["./configure", *CONFIGURE], cwd=tree, env=env, check=True)
            subprocess.run([ELISP, "check-config", tree / "src/config.h"], env=env, check=True)
            subprocess.run(["make", f"-j{jobs}", "-C", tree / "lib", "-f", "Makefile", "-f", "-", "lp-headers"],
                           input=b"lp-headers: $(BUILT_SOURCES)\n", env=env, check=True)
            if bootstrap is None:
                session["local_generator"] = True
                # The private input may have been built before. Never
                # start from another tree's bytecode or portable dump.
                for folder in ("lisp", "admin/unidata"):
                    if (tree / folder).resolve() != tree / folder:
                        raise ValueError("Redirected source in bootstrap tree")
                    for file in (tree / folder).rglob("*.elc"):
                        file.unlink()
            else:
                (scratch / "generator-emacs").symlink_to(bootstrap)
            settings = KIT["import_settings"](tree)
            session["native_sources"] = KIT["native_inventory"](tree, settings)
            session["settings"] = settings
        yield tree, session
        keep = False
    except NativeImportError as exc:
        try:
            session.update(name=scratch.name, key=checkpoint_key(tree, work, env, session))
        except (ValueError, OSError) as invalid:
            # Unrepresentable dependencies fall back to full IR comparison.
            print(f"Cannot preserve configuration: {invalid}", flush=True)
            keep = False
        else:
            exc.snapshot = session
            keep = True
        raise
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        if "settings" in session:
            raise
        # No C imports have started. A half-configured clone is not safe
        # to reuse, but the already completed Lispect tools are independent.
        raise NativeImportError(f"Emacs configuration failed: {exc}") from exc
    finally:
        if not keep:
            shutil.rmtree(scratch)


@contextmanager
def import_lock(work):
    with (work / "native-import.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise ValueError("An import is already using this workspace") from exc
        yield


def prepare_native(source, tree, kit, work, jobs, env, links, objects, session, compile_app, retry):
    settings = session["settings"]
    core = settings["core"]
    src = tree / "src"
    local = session.get("local_generator")
    boot = Path("/usr/bin/false") if local else tree.parent / "generator-emacs"
    marks = None
    stage = session.get("stage", "globals")
    try:
        if stage == "globals":
            header = src / "epaths.h"
            REBUILD["save"](header, KIT["bundle_header"](header.read_text()).encode())
        if stage in ("globals", "documentation"):
            cache = work / "compiled/build" if compile_app else None
            gnu = native_group(tree, kit, "gnu", settings["gnu"]["objects"], jobs, settings["gnu"],
                               build=cache, work=work, retry=retry, session=session)
            helpers = native_group(tree, kit, "helpers", [name + ".o" for name in (*KIT["PROGRAMS"], "pop")],
                                   jobs, settings["helpers"], build=cache, work=work, retry=retry, session=session)
            members = None
            if len(gnu) == len(settings["gnu"]["objects"]) and "make-docfile.o" in helpers:
                members = bootstrap_members(gnu, helpers["make-docfile.o"])
                print(f"make-docfile needs {len(members)} of {len(gnu)} archive members", flush=True)
            doc = doc_tool(kit, work, jobs, links["make-docfile"], members)
            docs = core["docs"]
            if stage == "globals":
                REBUILD["save"](src / "globals.h", capture(doc, "-d", ".", "-g", *docs, cwd=src))
                stage = session["stage"] = "documentation"
            REBUILD["save"](tree / "etc/DOC", capture(doc, "-d", ".", *core["machine"], *docs, cwd=src))
            stage = session["stage"] = "adapters"
        # Never rescan the rewritten C files with make-docfile on retry.
        if stage == "adapters":
            marks = adapters(source, tree, kit, jobs, env["SDKROOT"])
            (src / "buildobj.h").write_text("".join(f'"{n}",\n' for n in (*objects, *KIT["PORTS"])))
            stage = session["stage"] = "charsets"
        for step, folder, following in (("charsets", "admin/charsets", "unicode"),
                                        ("unicode", "admin/unidata", "ready")):
            if stage == step:
                goals = ["all"]
                if local and step == "unicode":
                    # charscript and emoji-zwj need no Emacs. The pinned
                    # tree already includes the macuvs.h needed by macfont.
                    # Other Unicode data must wait until after linking.
                    generate_input(tree, boot, env, folder, ["charscript.el", "emoji-zwj.el"], jobs=jobs)
                    generate_input(tree, boot, env, "lisp", ["update-subdirs"])
                    session["resource_step"] = 1
                    stage = session["stage"] = following
                    continue
                if step == "unicode" and ((source / "admin/unidata/unidata-gen.elc").exists()
                                          or (source / "lisp/international/uni-category.el").exists()):
                    # An already built checkout can contain lazy accessors
                    # from a different generator. Refresh the private copy.
                    goals = ["-W", "unidata-gen.el", "all"]
                generate_input(tree, boot, env, folder, goals, jobs=jobs)
                stage = session["stage"] = following
        if stage != "ready":
            raise ValueError("Unknown native preparation stage")
        if marks is None:
            marks = capture(CORE, "mark-ir", "-"), capture(UNIT, ROOT / "emacs/mark-abi.lisp")
        return marks
    except NativeImportError:
        raise
    except (ValueError, OSError, subprocess.CalledProcessError) as exc:
        raise NativeImportError(f"Native preparation failed at {stage}: {exc}") from exc


def local_generator(tree, kit, work, jobs, env, session, links):
    """Make the data generator from the very native units we will install."""
    stage = session.get("generator_stage", "link")
    boot = tree / "src/bootstrap-emacs"
    launcher = boot.parent / "lispect-generator"
    build = work / "compiled/build"
    if stage == "link":
        groups = {g: [name for name, _ in session["native_sources"][g]] for g in ("gnu", "helpers", "core")}
        with REBUILD["prepare"](work / "compiled", kit):
            verified = KIT["compile_native"](kit, build, jobs, groups, None)
            KIT["link"](build, None, session["settings"]["core"]["link"], links, jobs, verified)
        binary = build / "core/temacs"
        for path in (boot, boot.parent / "temacs"):
            # Replace private copies atomically, never follow a stale link.
            with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
                copy = Path(tmp) / path.name
                shutil.copy2(binary, copy)
                copy.replace(path)
        stage = session["generator_stage"] = "dump"
    if stage == "dump":
        print("Bootstrap: dumping the source-built temacs using ldefs-boot.el", flush=True)
        (tree / "native-lisp").mkdir(exist_ok=True)
        dump = boot.with_suffix(".pdmp")
        dump.unlink(missing_ok=True)
        start_env = dict(env, LC_ALL="C", EMACSPATH=str(boot.parent),
                         EMACSDATA=str(tree / "etc"), EMACSDOC=str(tree / "etc"))
        with (work / "generator.log").open("wb") as log:
            subprocess.run(["./temacs", "-batch", "-l", "loadup", "--temacs=pbootstrap",
                            "--bin-dest", str(boot.parent) + "/", "--eln-dest", str(tree) + "/"],
                           env=start_env, cwd=boot.parent, stdout=log, stderr=subprocess.STDOUT, check=True)
        if dump.is_symlink() or not dump.is_file() or not dump.stat().st_size:
            raise ValueError("Source bootstrap did not produce a dump")
        # Several nested upstream recipes explicitly unexport EMACS*.
        # Restrict the source-built generator to this private tree even
        # when invoked by an indirect sub-make from a different directory.
        paths = {"EMACSLOADPATH": tree / "lisp", "EMACSDATA": tree / "etc",
                 "EMACSDOC": tree / "etc", "EMACSPATH": boot.parent}
        exports = "".join(f"export {key}={shlex.quote(str(value))}\n" for key, value in paths.items())
        REBUILD["save"](launcher, ("#!/bin/sh\nset -eu\n" + exports +
                                    f'exec {shlex.quote(str(boot))} "$@"\n').encode())
        launcher.chmod(0o700)
        stage = session["generator_stage"] = "unicode"
    if stage == "unicode":
        # Do not regenerate the already compiled macuvs.h during this pass.
        extra = (b".PHONY: lp-unicode\nlp-unicode: $(unifiles) $(addprefix $(unidir)/,"
                 b"charprop.el emoji-labels.el uni-scripts.el uni-confusable.el idna-mapping.el)\n")
        generate_input(tree, launcher, env, "admin/unidata", ["-W", "unidata-gen.el", "lp-unicode"],
                       jobs=jobs, extra=extra)
        stage = session["generator_stage"] = "resources"
    if stage == "resources":
        generate_resources(tree, launcher, env, session, lambda: jobs)
        session["resources"] = True
        stage = session["generator_stage"] = "ready"
    if stage != "ready":
        raise ValueError("Invalid source generator checkpoint")


def convert(source, kit, work, jobs, bootstrap=None, *, compile_app=False, retry=False, snapshot=None):
    # Keep the bootstrap-only environment out of the object cache keys.
    kit.mkdir(parents=True, exist_ok=retry)
    try:
        sdk = capture("xcrun", "--show-sdk-path").decode().strip()
        if not sdk:
            raise ValueError("Missing SDK path")
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        failure = NativeImportError(f"SDK lookup failed: {exc}")
        if snapshot:
            failure.snapshot = snapshot
        raise failure from exc
    env = dict(os.environ, PATH="/opt/homebrew/opt/texinfo/bin:/opt/homebrew/bin:" + os.environ["PATH"],
               SDKROOT=sdk, HOMEBREW_NO_AUTO_UPDATE="1", **CONFIGURE_ENV)
    with import_lock(work), configured_tree(source, work, bootstrap, env, snapshot, jobs) as (tree, session):
        build = work / "compiled/build"
        settings = session["settings"]
        core = settings["core"]
        links = KIT["helper_links"](settings["helpers"])
        inventory = session["native_sources"]
        objects = [name for name, _ in inventory["core"]]
        boot = tree.parent / "generator-emacs"
        local = bootstrap is None
        marks = prepare_native(source, tree, kit, work, jobs, env, links, objects, session, compile_app or local, retry)
        def generate(available):
            generate_resources(tree, boot, env, session, available)
        # The snapshot includes the isolated generator and every configured
        # dependency. A failure after linking can resume at that exact stage.
        linked = (local and session.get("restored") and
                  session.get("generator_stage") in ("dump", "unicode", "resources", "ready"))
        if not linked:
            native_group(tree, kit, "core", objects, jobs, core, work=work, retry=retry, marks=marks,
                         build=build if compile_app or local else None, session=session,
                         generate=None if local or session.get("resources") else generate)
        if local:
            try:
                local_generator(tree, kit, work, jobs, env, session, links)
            except (ValueError, OSError, subprocess.CalledProcessError, KeyboardInterrupt) as exc:
                stage = session.get("generator_stage", "link")
                raise NativeImportError(f"Source bootstrap failed at {stage}: {exc}") from exc
        import_elisp(tree, kit, work, jobs, retry, {
            "format": KIT["FORMAT"], "native": KIT["NATIVE_FORMAT"], "native_sources": inventory,
            "link": core["link"], "helper_links": links,
            "elisp": "lispect-elisp-1", "runtime": KIT["RUNTIME_FORMAT"]})
    print(f"Lispect sources ready in {kit}", flush=True)

if __name__ == "__main__":
    import argparse

    cli = argparse.ArgumentParser(description="Prepare the standalone C/Objective-C adapter harness")
    cli.add_argument("tool", type=Path)
    cli.add_argument("src", type=Path)
    cli.add_argument("generated", type=Path)
    args = cli.parse_args()
    src = args.src.resolve(strict=True)
    generated = args.generated.resolve(strict=True)
    if src == generated or src in generated.parents or generated in src.parents:
        cli.error("Keep generated adapters separate from Emacs source")
    write_adapters(args.tool.resolve(strict=True), src, generated, generated, harness=True)
