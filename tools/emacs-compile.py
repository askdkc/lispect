"""Compile a trusted Emacs checkout or an exported Lispect project on Apple silicon."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import runpy
import shlex
import shutil
import subprocess
import sys
import tempfile
import stat

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "tools/lispect"
INSTALL = runpy.run_path(str(ROOT / "tools/emacs-install.py"))
GENERATOR_PATH = "/opt/homebrew/opt/texinfo/bin:/opt/homebrew/bin:"
SOURCE_INPUTS = (
    "src/emacs.c", "src/alloc.c", "src/nsterm.m", "src/macfont.m", "src/macuvs.h",
    "src/emacs-module.in.h", "src/epaths.in", "lisp/loadup.el", "lisp/font-lock.el",
    "lisp/COPYING", "lisp/README", "lisp/term/README", "autogen.sh", "configure.ac",
    "Makefile.in", "lib-src/rcs2log", "nextstep/Cocoa/Emacs.base/Contents/PkgInfo",
    "nextstep/templates/Info.plist.in", "nextstep/templates/InfoPlist.strings.in",
    "build-aux/update-subdirs", "build-aux/make-info-dir", "build-aux/dir_top",
    "admin/charsets/mapconv", "admin/unidata/UnicodeData.txt", "admin/unidata/unidata-gen.el",
    "leim/SKK-DIC/SKK-JISYO.L",
    "lisp/emacs-lisp/loaddefs-gen.el", "lisp/international/ja-dic-cnv.el",
    *(f"{d}/Makefile.in" for d in ("src", "lib", "lib-src", "lisp", "leim", "admin/charsets",
                                    "admin/unidata", "admin/grammars", "doc/emacs", "doc/lispintro",
                                    "doc/lispref", "doc/misc")),
)


def bootstrap_inputs(program):
    # A literal two-line shell launcher is common on macOS. Never evaluate
    # shell syntax or change how the supplied program is invoked.
    paths = []
    while True:
        if not program.is_file() or not os.access(program, os.X_OK):
            raise ValueError(f"Expected an executable bootstrap Emacs: {program}")
        if program in paths or len(paths) >= 8:
            raise ValueError(f"Cyclic or excessive bootstrap launcher chain: {program}")
        paths.append(program)
        with program.open("rb") as stream:
            prefix = stream.read(4097)
        match = re.fullmatch(
            rb'#!/bin/sh\nexec (/[\w./+-]+|"/[\w ./+-]+") "\$@"\n?', prefix)
        if not match or len(prefix) > 4096:
            break
        program = Path(os.fsdecode(match[1].strip(b'"'))).resolve()
    if program.parent.name == "MacOS" and program.parent.parent.name == "Contents":
        dump = program.parent / "libexec" / (program.name + ".pdmp")
        if dump.is_file():
            paths.append(dump.resolve(strict=True))
    return paths


def source_preflight(bootstrap, plan):
    if bootstrap:
        for path in bootstrap_inputs(bootstrap):
            print("Bootstrap input:", path)
    else:
        print("Bootstrap: build temacs from the input sources (no installed Emacs)")
    missing = [name for name in ("make", "clang", "as", "ld", "ar", "xcrun", "codesign")
               if not shutil.which(name)]
    search = GENERATOR_PATH + os.environ.get("PATH", "")
    missing.extend(name for name in ("autoconf", "makeinfo") if not shutil.which(name, path=search))
    if missing:
        problem = "Missing Emacs build tools: " + ", ".join(missing)
        if not plan:
            raise ValueError(problem)
        print(problem)


def pinned(source):
    problems = []
    for row in (ROOT / "bench/emacs/core/source.sha256").read_text().splitlines():
        expected, name = row.split()
        path = source / "src" / name
        if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            problems.append(name)
    if problems:
        raise ValueError("Emacs 31.1.90 source does not match the selected adapters: " + ", ".join(problems))


def plan_compiler():
    # The release Makefile selects its signed compiler instead of shipping
    # the standalone verifier sources and the bootstrap seed.
    packaged = (ROOT / "Makefile").read_bytes().startswith(b"LISPECT_PREBUILT := lispect\n")
    prebuilt = "lispect" if packaged else os.getenv("LISPECT_PREBUILT")
    if prebuilt:
        tool = (ROOT / prebuilt).resolve(strict=True)
        if not tool.is_file() or not os.access(tool, os.X_OK):
            raise ValueError(f"Invalid prebuilt Lispect compiler: {tool}")
        print("Prebuilt Lispect:", tool)
        return
    check = runpy.run_path(str(ROOT / "tools/emacs-kernel.py"))["check_kernel"]
    count = check((ROOT / "compiler/lispect.lisp").read_bytes())
    print(f"Lispect bootstrap: {count} embedded sections checked in memory")


def run(*cmd):
    print("+", shlex.join(map(str, cmd)), flush=True)
    subprocess.run(cmd, cwd=ROOT, check=True)


def fingerprint(paths, exclude=None, *, published_as=None):
    """Content, relative names, file kinds and permissions, without invoking tools."""
    digest = hashlib.sha256()

    def visit(path, name, root):
        if path == exclude:
            return
        before = path.lstat()
        digest.update(os.fsencode(name) + b"\0")
        digest.update(before.st_mode.to_bytes(4, "big"))
        if stat.S_ISDIR(before.st_mode):
            with os.scandir(path) as entries:
                children = sorted(e.name for e in entries if e.name != ".DS_Store")
            for child in children:
                visit(path / child, name + "/" + child, root)
        elif stat.S_ISLNK(before.st_mode):
            target = path.resolve(strict=True)
            if root not in target.parents or (exclude and (target == exclude or exclude in target.parents)):
                raise ValueError(f"Cannot cache link outside the input tree: {path}")
            digest.update(os.fsencode(os.readlink(path)) + b"\0")
        elif stat.S_ISREG(before.st_mode):
            digest.update(before.st_size.to_bytes(8, "big"))
            with path.open("rb") as stream:
                for block in iter(lambda: stream.read(262144), b""):
                    digest.update(block)
        else:
            raise ValueError(f"Unexpected build input: {path}")
        after = path.lstat()
        if (before.st_ino, before.st_ctime_ns) != (after.st_ino, after.st_ctime_ns):
            raise ValueError(f"Changed while checking build inputs: {path}")

    if published_as is not None and len(paths) != 1:
        raise ValueError("Only a single staged bundle may be relocated")
    for path in sorted(paths):
        visit(path, str(published_as or path), path)
    return digest.hexdigest()


def compiler_inputs():
    # The ARM64 bootstrap and the three Emacs tools read top-level compiler
    # sources. A separate SBCL tree and benchmark results do not participate.
    paths = [ROOT / name for name in ("runtime", "bootstrap", "emacs", "Makefile", "tools/lispect", "tools/native-unit.py", "lispect",
                                      "bench/emacs/editor.lisp", "bench/emacs/core/source.sha256",
                                      "proof/translation.lisp", "examples/closures.lisp", "examples/collector.lisp")]
    paths.extend(p for p in (ROOT / "compiler").iterdir() if p.suffix in (".lisp", ".h") and p.is_file())
    for directory in ("tools", "tests"):
        paths.extend((ROOT / directory).glob("emacs-*"))
    return [p for p in paths if p.exists()]


def compiler_key():
    tools = {}
    for program in ("make", "clang", "as", "ld", "ar", "xcrun", "codesign", "z3", "autoconf", "makeinfo"):
        path_env = GENERATOR_PATH + os.environ.get("PATH", "") if program in ("autoconf", "makeinfo") else None
        executable = shutil.which(program, path=path_env)
        if executable:
            path = Path(executable).resolve()
            info = path.stat()
            tools[program] = [str(path), info.st_size, info.st_mtime_ns, info.st_ctime_ns]
    settings = {k: os.getenv(k) for k in ("PATH", "SDKROOT", "DEVELOPER_DIR", "TOOLCHAINS",
                                          "MACOSX_DEPLOYMENT_TARGET", "CPATH", "LIBRARY_PATH",
                                          "CC", "CFLAGS", "OBJC", "OBJCFLAGS", "PKG_CONFIG_PATH")}
    # A compiler selected outside the checkout can change without a
    # single edit under compiler/ or bootstrap/.
    for key in ("LISPECT_PREBUILT", "BOOT_HOST"):
        override = os.getenv(key)
        if override:
            executable = (shutil.which(override) if key == "BOOT_HOST" and "/" not in override else override)
            if not executable:
                raise ValueError(f"Cannot find {key} executable")
            path = (ROOT / executable).resolve(strict=True)
            if not path.is_file() or not os.access(path, os.X_OK):
                raise ValueError(f"Expected an executable file for {key}")
            tools[key] = [str(path), fingerprint([path])]
    host = translator_host()
    if host:
        tools["translator_host"] = [str(host), fingerprint([host])]
    inputs = [fingerprint(compiler_inputs()), tools, settings,
              os.uname().release, os.uname().machine]
    return hashlib.sha256(json.dumps(inputs, sort_keys=True).encode()).hexdigest()


def record(path, state):
    data = json.dumps(state, sort_keys=True, indent=2) + "\n"
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as tmp:
        tmp.write(data)
    Path(tmp.name).replace(path)


def artifacts(dest):
    inputs = [dest / "Lispect.app", dest / "editor/commands.eln"]
    if (dest / "build/runtime.json").exists() or (dest / "build/runtime").is_dir():
        inputs.extend([dest / "build/runtime.json", dest / "build/runtime/site-start.el"])
    return fingerprint(inputs)


def reuse_build(state, receipt, kit, dest, output, plan):
    if state["kit_hash"] != fingerprint([kit]):
        raise ValueError("Lispect inputs changed. Choose a separate work directory for the edited kit.")
    if not output:
        print("Reusing verified Lispect sources:", kit)
    elif state.get("install_pending", {}).get("path") == str(output) and os.path.lexists(output):
        pending = state["install_pending"]
        if (output.is_symlink() or not output.is_dir() or pending["hash"] != fingerprint([output])
                or state["audit"] != artifacts(dest)):
            raise ValueError("App or build inputs changed since publication. Refusing to launch.")
        print("Resume: installed app verification only:", output)
        if not plan:
            with build_environment(receipt.parent, receipt.parent / "compiler"):
                INSTALL["verify"](output, project=pending["project"])
            confirm_install(state, receipt, output)
    elif os.path.lexists(output):
        if (state.get("installed") != str(output) or output.is_symlink()
                or state.get("installed_hash") != fingerprint([output])):
            raise ValueError("Existing app does not match this build. Choose a new .app output.")
        print("Already installed, no build needed:", output)
        if not plan:
            run("/usr/bin/codesign", "--verify", "--deep", "--strict", output)
    else:
        if state.get("audit") != artifacts(dest):
            raise ValueError("Audited app or editor module changed. Refusing to publish.")
        print("Reusing audited app:", dest)
        if not plan:
            with build_environment(receipt.parent, receipt.parent / "compiler"):
                publish(state, receipt, dest, output)
    if plan:
        print("Plan only. No compiler, build, or installation was started.")


def publish(state, receipt, dest, output):
    def checkpoint(app, project):
        # Bind the verified staging copy to its final name before the
        # exclusive rename. An unrelated existing app must never be run.
        state["install_pending"] = {"path": str(output), "project": project,
                                    "hash": fingerprint([app], published_as=output)}
        record(receipt, state)

    INSTALL["install"](dest, output, before_publish=checkpoint)
    confirm_install(state, receipt, output)


def confirm_install(state, receipt, output):
    pending = state["install_pending"]
    if (pending["path"] != str(output) or output.is_symlink()
            or fingerprint([output]) != pending["hash"]):
        raise ValueError("App changed during installed verification")
    state.update(installed=str(output), installed_hash=pending["hash"])
    del state["install_pending"]
    record(receipt, state)


@contextmanager
def build_environment(work, tools):
    """Keep subprocess staging and compiler caches on the selected volume."""
    scratch = work / "tmp"
    if scratch.is_symlink():
        raise ValueError("Redirected temporary directory")
    scratch.mkdir(mode=0o700, exist_ok=True)
    home = scratch / "home"
    if home.is_symlink():
        raise ValueError("Redirected build home")
    home.mkdir(mode=0o700, exist_ok=True)
    tmp = str(scratch) + "/"
    settings = dict(TMPDIR=tmp, TMP=tmp, TEMP=tmp, LISPECT_STAGE_DIR=str(scratch),
                    HOME=str(home), XDG_CONFIG_HOME=tmp + "config", XDG_DATA_HOME=tmp + "data",
                    XDG_STATE_HOME=tmp + "state",
                    CLANG_MODULE_CACHE_PATH=tmp + "clang",
                    XDG_CACHE_HOME=tmp + "cache", PYTHONDONTWRITEBYTECODE="1",
                    LISPECT_EMACS_BIN=str(tools))
    removed = os.environ.keys() - INSTALL["isolated_environment"]().keys()
    previous = {name: os.environ.get(name) for name in removed | settings.keys()}
    try:
        for name in removed:
            del os.environ[name]
        os.environ.update(settings)
        yield
    finally:
        for name, old in previous.items():
            if old is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = old


def translator_host():
    """Locate the native compiler, not the shell launcher or an editor."""
    override = os.environ.get("LISPECT_PREBUILT")
    candidates = [ROOT / override] if override else [ROOT / "lispect", ROOT / "target/arm64/lispect"]
    if not override:
        command = shutil.which("lispect")
        if command:
            path = Path(command).resolve()
            candidates.append(path.parents[1] / "lispect" if path.parent.name == "tools" else path)
    for path in candidates:
        if path.is_file() and os.access(path, os.X_OK):
            return path.resolve(strict=True)
    return None


def prepare_tools(directory, jobs, known):
    host = translator_host()
    if not host:
        raise ValueError("A native Lispect compiler is required. Set LISPECT_PREBUILT to its absolute path.")
    directory.mkdir(parents=True, exist_ok=True)
    client = directory / "lispect"
    if not os.path.lexists(client):
        client.symlink_to(host)
    if client.resolve(strict=True) != host or not client.is_file():
        raise ValueError("Private Lispect host changed")
    completed = prepared_tools(directory)
    pending = [name for name in ("core", "unit", "emacs") if
               not completed.get("lispect-" + name) or
               completed["lispect-" + name] != known.get("lispect-" + name)]
    if not pending:
        return
    # Stage the translator builder only once. Its Lispect source assembles
    # the same inputs on both a checkout and a standalone installation.
    with tempfile.TemporaryDirectory(dir=directory) as staging:
        builder = Path(staging) / "prepare"
        run(host, "build", "--arm64", ROOT / "tools/emacs-prepare.lisp", "-o", builder)

        def build_one(name):
            binary = Path(staging) / ("lispect-" + name)
            run(builder, name, host, binary)
            if binary.is_symlink() or not binary.is_file() or not os.access(binary, os.X_OK):
                raise ValueError(f"Invalid Lispect translator: {name}")
            binary.replace(directory / binary.name)

        with ThreadPoolExecutor(max_workers=min(len(pending), jobs)) as pool:
            list(pool.map(build_one, pending))


def prepared_tools(directory):
    # Only completed Make targets count. A release uses a symlink to its
    # packaged compiler, whereas a checkout bootstraps a private binary.
    completed = {}
    if directory.is_symlink():
        raise ValueError("Redirected compiler workspace")
    for name in ("lispect", "lispect-core", "lispect-unit", "lispect-emacs"):
        path = directory / name
        if path.with_name(name + ".tmp").is_symlink() or (name != "lispect" and path.is_symlink()):
            raise ValueError(f"Unexpected tool symlink: {path}")
        if os.path.lexists(path):
            target = path.resolve(strict=True)
            if not target.is_file() or not os.access(target, os.X_OK):
                raise ValueError(f"Invalid compiler output: {path}")
            completed[name] = fingerprint([target])
    return completed


def compile_project(args):
    source = args.source.expanduser().resolve(strict=True)
    project = (source / "kit.json").is_file()
    if project:
        if args.emit_lispect:
            raise ValueError("Input is already a Lispect project")
        config = json.loads((source / "kit.json").read_text())
        if not isinstance(config, dict) or config.get("format") != "lispect-emacs-arm64-1":
            raise ValueError("Unknown Lispect project format")
    else:
        missing = [name for name in SOURCE_INPUTS if not (source / name).is_file()]
        if missing:
            raise ValueError(f"Expected an Emacs source tree, missing in {source}: " + ", ".join(missing))
        if not os.access(source / "autogen.sh", os.X_OK):
            raise ValueError("Emacs autogen.sh must be executable")
        pinned(source)
    in_tree = args.in_tree and not project and not args.output and not args.emit_lispect
    if in_tree and ((source / "nextstep").is_symlink() or not (source / "nextstep").is_dir()):
        raise ValueError("Expected a regular nextstep directory")
    default_app = source / "nextstep/Emacs.app" if in_tree else source.parent / "Lispect Emacs.app"
    output = args.output or (None if args.emit_lispect else default_app)
    if output:
        output = output.expanduser().absolute()
        output = output.parent.resolve() / output.name
        if output.suffix != ".app" or output.is_symlink():
            raise ValueError("Choose a new .app output. Existing apps are preserved.")
    # Split conversion/compilation must find the same cached library objects
    # as the single-command path, even when the project has a custom name.
    anchor = args.emit_lispect.expanduser().resolve() if args.emit_lispect else source
    default_work = anchor.parent / (anchor.name + "-lispect-build")
    if (project and source.name == "kit" and
            any((source.parent / "compiled" / marker).is_file()
                for marker in ("native.pending", "build/strict.pending", "native.complete"))):
        default_work = source.parent
    work_arg = (args.work or default_work).expanduser()
    if work_arg.is_symlink():
        raise ValueError("Refusing to use a symlink as the compiler work directory")
    work = work_arg.resolve()
    kit = source if project else (args.emit_lispect or work / "kit").expanduser().resolve()
    dest = work / "compiled"
    for path in (work, kit):
        if not re.fullmatch(r"/[a-zA-Z0-9_./+-]+", str(path)):
            raise ValueError(f"Unsupported compiler work path: {path}")
    if work == source or source in work.parents or (work in source.parents and not (project and source == work / "kit")):
        raise ValueError("Keep the work directory separate from the input tree")
    if not project and (kit == source or source in kit.parents or kit == work or work in kit.parents and kit != work / "kit"
                        or kit in work.parents or kit in source.parents):
        raise ValueError("Choose a separate Lispect project directory")
    protected = [kit, dest, *(work / name for name in ("compiler", "selfhost", "tmp", "rebuilt", "logs"))]
    if not in_tree:
        protected.append(source)
    if output and any(p == output or p in output.parents or output in p.parents for p in protected):
        raise ValueError("Keep the output app separate from the sources, kit and compiler cache")
    if args.emit_lispect and args.emit_lispect.expanduser().is_symlink():
        raise ValueError("Refusing to use a symlink as the project directory")
    receipt = work / "emacs-build.json"
    if receipt.is_symlink() or dest.is_symlink():
        raise ValueError("Redirected build state")
    state = json.loads(receipt.read_text()) if receipt.is_file() else {}
    resume = project
    checked_kit = None
    retry_import = bool(state.get("import_pending"))
    retry_tools = "tools_pending" in state
    if retry_tools and (retry_import or state.get("audit") or state.get("audit_pending")
                        or os.path.lexists(dest) or (not project and os.path.lexists(kit))
                        or project != ("source" not in state)
                        or prepared_tools(work / "compiler") != state["tools_pending"]):
        raise ValueError("Unexpected or changed partial compiler build")
    if retry_import and (project or state.get("audit") or (kit / "kit.json").exists()):
        raise ValueError("Unexpected partial import state")
    if state:
        if state.get("kit") != str(kit) or state.get("version") != 1:
            raise ValueError("Work directory belongs to a different project")
        if not project:
            if state.get("source") != str(source) or state.get("source_hash") != fingerprint(
                    [source], source / "nextstep/Emacs.app" if in_tree else None):
                raise ValueError("Source changed. Use a fresh work directory to import it.")
            selected = args.bootstrap or state.get("bootstrap")
            generator = Path(selected).expanduser().resolve() if selected else None
            if (state.get("bootstrap") != (str(generator) if generator else None) or
                    state.get("bootstrap_hash") != (fingerprint(bootstrap_inputs(generator)) if generator else None)):
                raise ValueError("Bootstrap changed. Use a fresh work directory.")
            resume = not retry_import and not retry_tools
        if state.get("compiler") != compiler_key():
            raise ValueError("Build tools changed. Use a fresh work directory.")
        if not retry_tools and not retry_import and (state.get("audit") or not output):
            reuse_build(state, receipt, kit, dest, output, args.plan)
            return
        if (not project and not retry_tools) or state.get("audit_pending"):
            checked_kit = fingerprint([kit])
        if not project and state.get("kit_hash") != checked_kit:
            raise ValueError("Converted sources changed. Compile the edited project directly.")
    if output and os.path.lexists(output):
        raise ValueError("Choose a new .app output. Existing apps are preserved.")
    if state.get("audit_pending"):
        if (retry_import or not output or state.get("kit_hash") != checked_kit
                or state["audit_pending"] != artifacts(dest)):
            raise ValueError("Inputs changed since the failed audit. Refusing to publish.")
        print("Resume: bundle audit only", flush=True)
        if args.plan:
            print("Plan only. No compiler, audit, or installation was started.")
            return
        if (work / "compiler").is_symlink():
            raise ValueError("Unexpected symlink in compiler workspace")
        with build_environment(work, work / "compiler"):
            audit_and_publish(kit, dest, output, state, receipt)
        return
    if not resume and not retry_import and not retry_tools and (os.path.lexists(kit) or work.exists()):
        raise ValueError("Choose a new work directory or compile the previously emitted kit")
    tools = work / "compiler"
    if tools.is_symlink() or (work / "selfhost").is_symlink():
        raise ValueError("Unexpected symlink in compiler workspace")
    print("Input:", source, flush=True)
    print("Lispect tools:", tools, flush=True)
    print("Temporary files:", work / "tmp", flush=True)
    if project:
        driver = runpy.run_path(str(ROOT / "tools/emacs-kit.py"))
        runtime, names, groups = driver["project_inputs"](kit, config)
        for group, inputs in groups.items():
            print(f"{group}: {len(inputs)} Lispect units")
        if "native_sources" in config:
            inventory = config["native_sources"]
            files = [path for group in groups for _, path in inventory[group]]
            objc = sum(path.endswith(".m") for path in files)
            print(f"Configured sources: {len(files)-objc} C, {objc} Objective-C, "
                  f"{len(inventory['ports'])} replaced by Lispect ports")
        if runtime:
            print("Runtime: project-local Lispect sources")
        if names:
            print(f"Elisp: {len(names)} Lispect modules")
        else:
            print("Legacy project with Emacs Lisp resources")
    elif args.plan:
        for directory in ("src", "lib", "lib-src"):
            paths = [p for p in (source / directory).rglob("*") if p.suffix in {".c", ".m"} and p.is_file()]
            print(f"{directory}: {len(paths)} C/Objective-C inputs before target selection")
        print(f"lisp: {len(list((source / 'lisp').rglob('*.el')))} Elisp inputs before generated libraries")
        print(f"etc: {len(list((source / 'etc').rglob('*.el')))} additional Elisp resources")
    if not project:
        print("Translation: configured ARM64 units and Elisp modules ->", kit)
    if output:
        print("Compile: Lispect project ->", dest)
        print("Publish:", output)
    else:
        print("Bootstrap cache:", dest)
    retry_eln = False
    retry_bundle = False
    retry_capture = False
    if retry_import:
        if any(path.is_symlink() for path in kit.rglob("*")) or (dest / "build").is_symlink():
            raise ValueError("Redirected partial import")
        print("Resume: C/Objective-C and Elisp import with checked module reuse")
        if state.get("configure_snapshot"):
            print("A saved configuration is available. Dependencies will be validated before reuse.")
            stage = state["configure_snapshot"].get("stage")
            if stage and stage != "ready":
                print("Pending native preparation:", stage)
            steps = state["configure_snapshot"].get("resource_step", 0)
            if steps:
                print("Completed resource steps:", steps)
    if retry_tools:
        print("Resume: compiler preparation,", len(state["tools_pending"]), "verified tools")
    if resume and work.exists() and not retry_tools:
        pending = dest / "native.pending"
        complete = dest / "native.complete"
        retry_capture = (dest / "build/capture.pending").is_file()
        retry_eln = ((retry_capture or (dest / "build/strict.pending").is_file())
                     and complete.is_file() and complete.read_text() == str(kit))
        if not retry_eln and (not pending.is_file() or pending.read_text() != str(kit)):
            raise ValueError("Use a new work directory or the matching pending build")
        if retry_eln and state and state["kit_hash"] != (checked_kit or fingerprint([kit])):
            raise ValueError("Project changed since the native link. Use a fresh work directory.")
        retry_bundle = retry_eln and (dest / "build/bundle.pending").is_file()
        print("Resume:", "Elisp capture" if retry_capture else
              "bundle assembly, signing or verification" if retry_bundle else
              "Elisp" if retry_eln else "native modules")
    bootstrap = None
    if not resume:
        # Do not discover an installed Emacs, even if the caller happens
        # to run from an editor shell. Only an explicit override opts in.
        selected = args.bootstrap or state.get("bootstrap")
        bootstrap = Path(selected).expanduser().resolve() if selected else None
        source_preflight(bootstrap, args.plan)
    if args.plan:
        if not state and not project:
            plan_compiler()
        print("Plan only. No compiler, build, or installation was started.")
        return
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise ValueError("This Emacs target requires macOS arm64")
    fresh = not state
    if fresh:
        state = {"version": 1, "kit": str(kit), "compiler": compiler_key()}
        if not project:
            state.update(source=str(source), source_hash=fingerprint([source]),
                         bootstrap=str(bootstrap) if bootstrap else None,
                         bootstrap_hash=fingerprint(bootstrap_inputs(bootstrap)) if bootstrap else None)
    if not work.exists():
        work.mkdir(parents=True)
    with build_environment(work, tools):
        if not retry_bundle and not retry_capture:
            try:
                prepare_tools(tools, args.jobs, state.get("tools_pending", state.get("tools", {})))
            except (OSError, subprocess.CalledProcessError):
                if fresh or retry_tools:
                    state["tools_pending"] = prepared_tools(tools)
                    record(receipt, state)
                raise
            state.pop("tools_pending", None)
            state["tools"] = prepared_tools(tools)
        compile_units(source, kit, work, dest, args.jobs, bootstrap, resume, retry_eln, output, state, receipt)


def compile_units(source, kit, work, dest, jobs, bootstrap, resume, retry_eln, output, state, receipt):
    if not resume:
        importer = runpy.run_path(str(ROOT / "tools/emacs-import.py"))
        options = {"retry": True} if state.get("import_pending") else {}
        if "configure_snapshot" in state:
            options["snapshot"] = state.pop("configure_snapshot")
        try:
            importer["convert"](source, kit, work, jobs, bootstrap, compile_app=bool(output), **options)
        except importer["NativeImportError"] as exc:
            if hasattr(exc, "snapshot"):
                state["configure_snapshot"] = exc.snapshot
            state.update(import_pending=True, kit_hash=fingerprint([kit]))
            record(receipt, state)
            if isinstance(exc.__cause__, KeyboardInterrupt):
                print(str(exc), flush=True)
                raise exc.__cause__ from None
            raise
        state.pop("import_pending", None)
        if (fingerprint([source]) != state["source_hash"]
                or (bootstrap and fingerprint(bootstrap_inputs(bootstrap)) != state["bootstrap_hash"])
                or compiler_key() != state["compiler"]):
            raise ValueError("Inputs changed during conversion")
    current = fingerprint([kit])
    if state.get("kit_hash") != current:
        if retry_eln or (resume and source != kit):
            raise ValueError("Project changed during build preparation")
        if resume and state.get("kit_hash"):
            # An edited project is no longer a faithful result for the original input.
            state.pop("source_hash", None)
        state["kit_hash"] = current
        record(receipt, state)
    if output:
        if retry_eln:
            run(CLI, "emacs", "retry", dest, str(jobs))
        else:
            run(CLI, "emacs", "rebuild", kit, dest, str(jobs))
        audit_and_publish(kit, dest, output, state, receipt)


def audit_and_publish(kit, dest, output, state, receipt):
    try:
        run(sys.executable, "-B", ROOT / "tests/emacs-kit.py", kit, dest)
    except (OSError, subprocess.CalledProcessError):
        # A failed audit grants no installation rights. Record the exact
        # candidate only to allow a repeat of the complete audit.
        if not state.get("audit_pending"):
            state["audit_pending"] = artifacts(dest)
            record(receipt, state)
        raise
    if fingerprint([kit]) != state["kit_hash"] or compiler_key() != state["compiler"]:
        raise ValueError("Build inputs changed during compilation")
    candidate = artifacts(dest)
    if state.get("audit_pending", candidate) != candidate:
        raise ValueError("Candidate changed during audit")
    state.pop("audit_pending", None)
    state["audit"] = candidate
    record(receipt, state)
    publish(state, receipt, dest, output)


def main(argv):
    parser = argparse.ArgumentParser(prog="lispect compile", description=__doc__,
                                     epilog="On Apple silicon, use lispect compile FILE -o EXE for a .php, .go, .c, .cpp, .m, .swift, .ll or .lir file.")
    parser.add_argument("source", type=Path, help="Emacs 31.1.90 directory or generated Lispect project")
    parser.add_argument("--in-tree", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--emacs", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("-o", "--output", type=Path, help="new installable .app path")
    parser.add_argument("--emit-lispect", type=Path, metavar="DIR", help="retain converted sources and stop unless -o is given")
    parser.add_argument("--work", type=Path, help="persistent work and incremental compiler cache")
    parser.add_argument("--bootstrap", type=Path, help="optional external generator instead of building one from source")
    parser.add_argument("--jobs", "-j", type=int, default=6)
    parser.add_argument("--plan", action="store_true", help="read-only source and path preflight")
    args = parser.parse_args(argv)
    if not 1 <= args.jobs <= 64:
        parser.error("jobs must be 1..64")
    try:
        compile_project(args)
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main(sys.argv[1:])
