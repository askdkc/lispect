"""Recompile every configured upstream unit without the Emacs source adapters."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
driver = runpy.run_path(str(ROOT / "tools/emacs-compile.py"))
native = runpy.run_path(str(ROOT / "tools/native-unit.py"))


def symbol_modules(runtime, allocator):
    """Connect the checked dynamic symbol guard to upstream's private tree."""
    for layout in (b'(record "%struct.mem_node" natural ptr ptr ptr ptr ptr i32 i32)',
                   b'(record "%struct.pdumper_loaded_dump" natural i64 i64)',
                   b'(global "@mem_root" mutable ptr "internal unnamed_addr" "null" "align 8")',
                   b'(global "@mem_z" mutable "%struct.mem_node" "internal" "zeroinitializer" "align 8")'):
        if layout not in allocator:
            raise ValueError(f"unsupported Emacs heap layout: {layout!r}")
    lookup = (ROOT / "tests/native-symbol-lookup.lir").read_bytes()
    abi = (runtime / "defun-abi.lisp").read_bytes()
    start = abi.index(b'(global "@dump_public"')
    body = abi[start:]
    if (body.count(b'(native ') != 1 or b'(native ("@lp_check_symbol"' not in body
            or body.count(b'"@lp_mem_z"') != 1 or body.count(b'"@mem_find"') != 1):
        raise ValueError("unexpected symbol guard ABI")
    # The lookup returns null both for a missing root and the sentinel.
    # Keep the block kind, extent, offset and pdumper checks intact.
    guard = (b'(native-module 1)\n(extern "@abort" void "" "noreturn")\n'
             b'(extern "@lp_symbol_allocation" ptr "" "" (ptr ""))\n'
             + body.replace(b'"@mem_find"', b'"@lp_symbol_allocation"').replace(b'"@lp_mem_z"', b'"null"')
             + b'\n(newline)\n')
    return allocator + lookup, guard


def link_and_boot(build, dest, kit, config, rows, compiler):
    def objects(group):
        return [dest / row["object"] for row in rows if row["object"].startswith(group + "/")]

    core = dest / "core"
    modules = symbol_modules(kit / "runtime", (core / "alloc.lir").read_bytes())
    for stem, program in zip(("guarded-alloc", "symbol-check"), modules):
        (dest / (stem + ".lir")).write_bytes(program)
        llvm = native["checked_llvm"](compiler, program)
        subprocess.run([*native["llvm_object_command"](["-O3", "-Wno-override-module"]),
                        "-", "-o", dest / (stem + ".o")], input=llvm.encode(), check=True)
    for row in rows:
        path = dest / row["object"]
        if (sha256(path.read_bytes()).hexdigest() != row["sha256"] or
                sha256(path.with_suffix(".lir").read_bytes()).hexdigest() != row["ir"]):
            raise ValueError(f"changed module: {path}")
    archive = dest / "libgnu.a"
    subprocess.run(["ar", "rcs", archive, *objects("gnu")], check=True)
    for name, flags in config["helper_links"].items():
        helper = dest / "helpers" / name
        extra = [dest / "helpers/pop.o"] if name == "movemail" else []
        subprocess.run(["clang", "-arch", "arm64", helper.with_suffix(".o"), *extra,
                        archive, *flags, "-o", helper], check=True)
    inputs = [dest / "guarded-alloc.o" if obj.name == "alloc.o" else obj for obj in objects("core")]
    subprocess.run(["clang", "-arch", "arm64", "-O2", "-o", "temacs", *inputs,
                    dest / "symbol-check.o", archive, *config["link"], "-Wl,-map,../link.map"],
                   cwd=core, check=True)
    subprocess.run([dest / "helpers/make-fingerprint", "temacs"], cwd=core, check=True)
    subprocess.run(["codesign", "--force", "--sign", "-", "temacs"], cwd=core, check=True)
    resources = build / "compiled/build"
    subprocess.run(["cp", "-cR", resources / "lisp", dest / "lisp"], check=True)
    (dest / "etc").symlink_to((resources / "etc").resolve(strict=True))
    (dest / "home").mkdir()
    env = dict(os.environ, HOME=str(dest / "home"), LC_ALL="C", EMACSPATH=str(core),
               EMACSDATA=str(dest / "etc"), EMACSDOC=str(dest / "etc"))
    shutil.copy2(core / "temacs", core / "bootstrap-emacs")
    with (dest / "bootstrap.log").open("wb") as log:
        subprocess.run(["./temacs", "-batch", "-l", "loadup", "--temacs=pbootstrap",
                        "--bin-dest", str(core) + "/", "--eln-dest", str(dest) + "/"],
                       cwd=core, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
    env["EMACSLOADPATH"] = str(dest / "lisp")
    result = subprocess.check_output(["./bootstrap-emacs", "-Q", "--batch", "--eval",
        '(progn (garbage-collect) (with-temp-buffer (insert "Lispect 日本語") (goto-char 1) '
        '(search-forward "日本語") (princ (list emacs-version (eobp)))))'],
        cwd=core, env=env, text=True)
    if result.strip() != "(31.1.90 t)":
        raise ValueError(f"upstream smoke test failed: {result}")
    print("Linked all upstream objects, built bootstrap dump and passed GC and UTF-8 search")


def compile_tree(build, dest, jobs):
    state = json.loads((build / "emacs-build.json").read_text())
    source = Path(state["source"])
    kit = Path(state["kit"])
    config = json.loads((kit / "kit.json").read_text())
    if driver["fingerprint"]([kit]) != state["kit_hash"]:
        raise ValueError("project changed since application build")
    if driver["fingerprint"]([source]) != state["source_hash"]:
        raise ValueError("source tree changed since application build")
    dest.mkdir(parents=True, exist_ok=False)
    with driver["build_environment"](dest, build / "compiler"):
        importer = runpy.run_path(str(ROOT / "tools/emacs-import.py"))
        sdk = importer["capture"]("xcrun", "--show-sdk-path").decode().strip()
        env = dict(os.environ, PATH="/opt/homebrew/opt/texinfo/bin:/opt/homebrew/bin:" + os.environ["PATH"],
                   SDKROOT=sdk, HOMEBREW_NO_AUTO_UPDATE="1", **importer["CONFIGURE_ENV"])
        with importer["configured_tree"](source, dest, Path(state["bootstrap"]), env, None, jobs) as (tree, session):
            if session["native_sources"] != config["native_sources"]:
                raise ValueError("configured source selection changed")
            settings = session["settings"]
            core = settings["core"]
            src = tree / "src"
            # Only generated headers change. In particular keep the original
            # allocator, GC, sort, terminal and Cocoa implementations.
            header = src / "epaths.h"
            header.write_text(importer["KIT"]["bundle_header"](header.read_text()))
            doc = build / "compiled/build/make-docfile"
            (src / "globals.h").write_bytes(importer["capture"](doc, "-d", ".", "-g", *core["docs"], cwd=src))
            (src / "buildobj.h").write_text("".join(f'"{n}",\n' for n in core["objects"]))
            tasks = []
            for group, folder in (("core", "src"), ("gnu", "lib"), ("helpers", "lib-src")):
                names = (core["objects"] if group == "core" else settings[group]["objects"]
                         if group == "gnu" else [obj for obj, _ in session["native_sources"][group]])
                (dest / group).mkdir()
                for name in names:
                    unit, flags = importer["KIT"]["unit_input"](group, name, settings[group])
                    tasks.append((tree / folder, unit, flags, dest / group / Path(name).name))

            def translate(task):
                cwd, unit, flags, obj = task
                cmd = native["clang_ir_command"]("clang", ["-std=gnu23", *flags], unit, "-")
                raw = subprocess.check_output(cmd, cwd=cwd)
                if (cwd / unit).read_bytes() != (source / cwd.name / unit).read_bytes():
                    raise ValueError(f"source adapter applied to {unit}")
                program, effects, llvm = native["import_native"](importer["UNIT"], raw, unit)
                obj.with_suffix(".lir").write_bytes(program)
                obj.with_suffix(".tsv").write_text(effects)
                return dict(source=str(Path(cwd.name, unit)), object=str(obj.relative_to(dest)),
                            functions=len(effects.splitlines()), ir=sha256(program).hexdigest(),
                            guards=llvm.count("call void @__lispect_"))

            def compile_module(row):
                obj = dest / row["object"]
                program = obj.with_suffix(".lir").read_bytes()
                if sha256(program).hexdigest() != row["ir"]:
                    raise ValueError(f"IR changed: {obj}")
                # Resolve incomplete external arrays exactly as in the optimized
                # app. Each provider is also checked and hashed as its own unit.
                links = providers.get(obj.with_suffix(".lir"), {})
                if links:
                    program = native["bind_arrays"](program, links)
                    row["array_bounds"] = {name.decode(): ty.decode() for name, (_, _, ty) in links.items()}
                llvm = native["checked_llvm"](importer["UNIT"], program)
                count = llvm.count("call void @__lispect_")
                if count < row["guards"]:
                    raise ValueError(f"guard lost: {obj}")
                row["guards"] = count
                subprocess.run([*native["llvm_object_command"](), "-", "-o", obj],
                               input=llvm.encode(), check=True)
                row["sha256"] = sha256(obj.read_bytes()).hexdigest()

            with ThreadPoolExecutor(max_workers=jobs) as pool:
                rows = list(pool.map(translate, tasks))
                print(f"Imported {len(rows)} unmodified source units", flush=True)
                providers = native["array_links"]((dest / "core").glob("*.lir"))
                list(pool.map(compile_module, rows))
            if driver["fingerprint"]([source]) != state["source_hash"]:
                raise ValueError("source changed during compilation")
            link_and_boot(build, dest, kit, config, rows, importer["UNIT"])
            (dest / "verified.json").write_text(json.dumps(rows, indent=2) + "\n")
            print(f"Compiled {len(rows)} native units, {sum(row['functions'] for row in rows)} functions, "
                  f"{sum(row['guards'] for row in rows)} guard calls")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path)
    parser.add_argument("dest", type=Path)
    parser.add_argument("-j", type=int, default=6)
    args = parser.parse_args()
    if not 1 <= args.j <= 64:
        parser.error("jobs must be 1..64")
    compile_tree(args.build.resolve(), args.dest.resolve(), args.j)
