"""Check packaging against an existing configured tree without running Emacs."""
from pathlib import Path
import gzip
import os
import re
import runpy
import sys


def read_only(event, args):
    if event == "open" and args[2] & (os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_TRUNC):
        raise AssertionError(event)
    if event in {"subprocess.Popen", "os.system", "os.mkdir", "os.rename", "os.remove", "os.rmdir"}:
        raise AssertionError(event)


sys.dont_write_bytecode = True
sys.addaudithook(read_only)
root = Path(__file__).resolve().parents[1]
driver = runpy.run_path(str(root / "tools/emacs-import.py"))
build = Path(sys.argv[1]).resolve()
tree = build / "src"
app = build / "Lispect.app/Contents"
res = app / "Resources"
reference = {p.relative_to(res) for p in res.rglob("*") if p.is_file()}


def menu(data):
    return set(re.findall(rb'^\* .*?: +\(([^)]+)\)', data, re.M))


def check_resources():
    # The Darwin installation list differs from the release archive list.
    # Verify the actual configured aliases (including info.info) against
    # the app, independently of whatever extra files exist under tree/info.
    make = (tree / "doc/misc/Makefile").read_text().replace("\\\n", " ")
    assert re.search(r"^INFO_INSTALL\s*=\s*\$\(INFO_COMMON\) \$\(DOCMISC_W32\)$", make, re.M)
    assert re.search(r"^DOCMISC_W32[ \t]*=[ \t]*$", make, re.M)
    common = re.search(r"^INFO_COMMON\s*=\s*(.+)$", make, re.M)[1].split()
    manuals = {name.removesuffix(".info") for name in common} | {"emacs", "eintr", "elisp"}
    expected = {Path("info", name + ".info.gz") for name in manuals}
    actual = {p for p in reference if p.parent == Path("info") and p.name.endswith(".info.gz")}
    assert expected == actual, expected ^ actual
    print(f"Verified {len(common)} installed misc manuals, {len(manuals)} total")
    planned = {}
    for file, rel, compress in driver["resource_files"](tree):
        assert rel not in planned and rel in reference, rel
        planned[rel] = file
        raw = file.read_bytes()
        installed = (res / rel).read_bytes()
        if rel == Path("info/dir"):
            # install-info can reorder and wrap descriptions.
            assert menu(raw) == menu(installed) and menu(raw)
            for name in menu(raw):
                assert Path("info", name.decode() + ".info.gz") in reference
        else:
            assert raw == (gzip.decompress(installed) if compress else installed), rel
    for file in (tree / "nextstep/Cocoa/Emacs.base/Contents/Resources").rglob("*"):
        if file.is_file():
            rel = file.relative_to(tree / "nextstep/Cocoa/Emacs.base/Contents/Resources")
            assert rel not in planned and file.read_bytes() == (res / rel).read_bytes()
            planned[rel] = file
    data = {rel for rel in reference if not rel.name.endswith((".el", ".elc", ".el.gz"))}
    assert data == planned.keys(), data ^ planned.keys()
    assert Path("lisp/COPYING") in data and Path("lisp/term/README") in data
    for program, folder in driver["KIT"]["PROGRAMS"].items():
        if folder:
            assert os.access(app / "MacOS" / folder / program, os.X_OK)
    assert (tree / "lib-src/rcs2log").read_bytes() == (app / "MacOS/libexec/rcs2log").read_bytes()
    print(f"Verified {len(data)} resource files, Info menu targets and helper inventory")


def check_modules():
    paths = driver["elisp_sources"](tree)
    inputs = {p.relative_to(tree) for p in paths}
    actual = {p.with_suffix("") if p.name.endswith(".gz") else p
              for p in reference if p.name.endswith((".el", ".el.gz"))}
    assert len(inputs) == len(paths) and inputs == actual, inputs ^ actual
    compiled = set()
    lazy = {}
    for path in paths:
        rel = path.relative_to(tree)
        if rel == Path("site-lisp/subdirs.el") and not path.exists():
            # The comparison tree creates this only during installation.
            recipe = (tree / "Makefile.in").read_text().split("write_subdir=", 1)[1].split("\n\n", 1)[0]
            source = "".join(line + "\n" for line in re.findall(r'echo "([^"]+)"', recipe)).encode()
        else:
            source = path.read_bytes()
        if rel.parent == Path("lisp/international") and rel.name.startswith("uni-"):
            refs = re.findall(rb'\("[^"]*/unidata-gen\.elc" \. -?\d+\)', source)
            if refs:
                lazy[rel] = len(refs)
                try:
                    driver["check_unicode_source"](rel, source)
                except ValueError as exc:
                    assert "temporary generator" in str(exc)
                else:
                    raise AssertionError(f"accepted dangling Unicode reference in {rel}")
            else:
                driver["check_unicode_source"](rel, source)
        if rel.parts[0] == "lisp" and driver["byte_compile_source"](source):
            compiled.add(rel.with_suffix(".elc"))
        target = res / rel
        installed = target.read_bytes() if target.is_file() else gzip.decompress(target.with_suffix(".el.gz").read_bytes())
        assert source == installed, rel
    actual_compiled = {p for p in reference if p.suffix == ".elc"}
    assert compiled == actual_compiled, compiled ^ actual_compiled
    print(f"Detected {sum(lazy.values())} temporary Unicode references in {len(lazy)} comparison files")
    print(f"Verified {len(inputs)} Elisp inputs and {len(compiled)} byte-compiler selections")


check_resources()
check_modules()

header = (tree / "src/epaths.h").read_text()
relocate = driver["KIT"]["bundle_header"]
updated = relocate(header)
assert '#define PATH_DUMPLOADSEARCH "../lisp"' in updated and relocate(updated) == updated
for key in ("PATH_LOADSEARCH", "PATH_REL_LOADSEARCH", "PATH_SITELOADSEARCH", "PATH_DATA", "PATH_DOC", "PATH_EXEC", "PATH_INFO"):
    try:
        relocate(re.sub(rf'^#define {key} ".*"$', f'#define {key} "/stale"', header, flags=re.M))
    except ValueError as exc:
        assert key in str(exc)
    else:
        raise AssertionError(f"accepted a stale {key}")
leaks = set()
for name in (build / "units/objects.txt").read_text().splitlines():
    path = build / "units" / Path(name).with_suffix(".ll")
    if path.is_file():
        try:
            driver["KIT"]["check_load_path"](tree, path, path.read_bytes())
        except ValueError:
            leaks.add(path.stem)
assert leaks == {"callproc", "comp", "lread"}, leaks
print("Seven bundle paths checked and three stale comparison-tree references detected")

# Exercise the actual projection receipt and pre-install audit on a small
# virtual bundle. The read-only hook also covers the negative cases.
from unittest.mock import patch

kit = driver["KIT"]
project = Path("/virtual/kit")
scratch = Path("/virtual/build")
contents = Path("/virtual/app/Contents")
resources = contents / "Resources"
modules = [Path("lisp/loadup.el"), Path("etc/sample.el"), Path("site-lisp/subdirs.el")]
files = {
    project / "elisp.txt": "".join(f"{name}\n" for name in modules).encode(),
    project / "bytecode.txt": b"loadup.el\n",
}
for name in modules:
    files[project / "elisp" / name.with_suffix(".lisp")] = b'(elisp-module 1)\n(atom "nil")'
for name in ("Info.plist", "PkgInfo", "MacOS/libexec/rcs2log", "Resources/lisp/COPYING", "Resources/info/cons-1.png"):
    files[project / "Contents" / name] = files[contents / name] = name.encode()


def save(path, data):
    files[path] = data.encode() if isinstance(data, str) else data


def project_all(programs, jobs, tool, mode, publish):
    assert mode == "project-elisp"
    for program in programs:
        publish(program, files[program], b"nil")


def glob(folder, pattern):
    return [p for p in files if folder in p.parents and p.match(pattern)]


with patch.dict(kit["REBUILD"], save=save), patch.dict(kit["PLAN"], translate_files=project_all, save=save), \
     patch.object(Path, "mkdir"), patch("os.utime"), patch.object(Path, "rglob", glob), \
     patch.object(Path, "read_bytes", lambda path: files[path]), \
     patch.object(Path, "is_file", lambda path: path in files), \
     patch.object(Path, "read_text", lambda path: files[path].decode()):
    kit["project_elisp"](project, scratch, resources / "lisp", 1, modules)
    files[resources / "lisp/loadup.elc"] = b"loader"
    verify = lambda: kit["verify_resources"](project, scratch, contents)
    verify()
    for path in (resources / "etc/sample.el", resources / "site-lisp/subdirs.el",
                 project / "elisp/lisp/loadup.lisp", resources / "lisp/COPYING", contents / "Info.plist",
                 resources / "unexpected.el"):
        old = files.get(path)
        files[path] = b"changed"
        try:
            verify()
        except ValueError:
            pass
        else:
            raise AssertionError(f"Accepted changed resource {path}")
        if old is None:
            del files[path]
        else:
            files[path] = old
    del files[resources / "info/cons-1.png"]
    try:
        verify()
    except ValueError:
        pass
    else:
        raise AssertionError("Accepted missing Info image")
print("Projection receipt, changed modules, missing assets and extra files checked")
