"""Compare optimized bundle checks to Darwin tools, without starting Emacs."""
from pathlib import Path
from time import perf_counter
from unittest.mock import patch
import io
import re
import runpy
import subprocess
import sys

driver = runpy.run_path(str(Path(__file__).with_name("emacs-kit.py")))
traps = driver["arm64_traps"]
header = bytes.fromhex("cffaedfe0c000001") + bytes(24)
brk = bytes.fromhex("40a22ad4")
text = brk + bytes(256 * 1024 - 8) + brk + brk + b"x" + brk + b"xyz"
binary = header + text + brk
section = f"  sectname __text\n   segname __TEXT\n      addr 0x1020\n      size {len(text):#x}\n    offset 32\n".encode()


class Sample:
    st_size = len(binary)

    def stat(self):
        return self

    def open(self, mode):
        return io.BytesIO(binary)


with patch.dict(traps.__globals__, run=lambda *_: section):
    assert traps(Sample()) == 3
    for bad in (b"", section * 2, section.replace(b"offset 32", b"offset 33"),
                section.replace(b"offset 32", b"offset 40")):
        with patch.dict(traps.__globals__, run=lambda *_: bad):
            try:
                traps(Sample())
            except ValueError:
                continue
            raise AssertionError("Accepted invalid text range")
print("ARM64 alignment, block boundaries, section limits and malformed headers passed")

if len(sys.argv) > 1:
    build = Path(sys.argv[1])
    for name in ("Lispect", "Standard"):
        exe = build / (name + ".app/Contents/MacOS/Emacs")
        start = perf_counter()
        with subprocess.Popen(["otool", "-tvV", exe], stdout=subprocess.PIPE) as proc:
            total = count = 0
            for line in proc.stdout:
                total += len(line)
                count += bool(re.search(rb"\bbrk\s+#0x5512\b", line)) if b"brk" in line else 0
            assert proc.wait() == 0
        middle = perf_counter()
        actual = traps(exe)
        end = perf_counter()
        assert count == actual, (name, count, actual)
        print(f"{name}: {actual} traps matched, streamed {total} disassembly bytes in "
              f"{middle-start:.3f}s, section scan {end-middle:.3f}s")
    calls = re.findall(r'symbols\("([^"]+)", "([^"]+)"\)', Path(driver["__file__"]).read_text())
    core = build / "src/src"
    query = driver["object_symbols"](core)
    for flags, obj in calls:
        result = query(flags, obj)
        assert isinstance(result, frozenset)
    assert query.cache_info().misses == len(set(calls))
    for flags, obj in set(calls):
        original = driver["run"]("nm", flags, core / obj, text=True)
        assert query(flags, obj) == {row.split()[-1] for row in original.splitlines() if row.strip()}
    print(f"{len(calls)} literal symbol queries, {len(set(calls))} nm calls, all results matched")

    # This is an existing linked binary. Its exported library symbols
    # give an upper bound on the bootstrap helper's direct requirements.
    importer = runpy.run_path(str(Path(__file__).resolve().parents[1] / "tools/emacs-import.py"))
    listing = driver["run"]("nm", "-g", build / "src/lib/libgnu.a", text=True)
    members = {}
    for line in listing.splitlines():
        if line.endswith(".o:") or line.endswith(".o):"):
            name = line.split("(")[-1].rstrip("):")
            members[name] = {"defines": [], "uses": []}
        elif line.strip():
            fields = line.split()
            members[name]["uses" if fields[-2] == "U" else "defines"].append(fields[-1])
    linked = driver["run"]("nm", "-gU", build / "src/lib-src/make-docfile", text=True)
    exports = {row.split()[-1] for row in linked.splitlines() if row.strip()}
    required = importer["bootstrap_members"](members, {"uses": sorted(exports)})
    assert {"c-ctype.o", "free.o"} <= set(required) and len(required) < len(members)
    print(f"Existing make-docfile references {len(required)} of {len(members)} archive members: {required}")
    # Reconstruct the comparison build's configured inputs from its object
    # list, archive and Makefile. The four ports are already substituted in
    # the comparison build, so restore their original source names here.
    kit = importer["KIT"]
    tree = build / "src"
    units = build / "units"
    core_objects = kit["REBUILD"]["objects"](units)
    objc = re.search(r"^NS_OBJC_OBJ\s*=\s*(.+)$", (core / "Makefile").read_text(), re.M)[1].split()
    gnu = [name if (tree / "lib" / name).is_file() else "malloc/" + name for name in members]
    settings = {"core": dict(objects=core_objects + ["region-cache.o", "sort.o", "dynlib.o", "terminfo.o"],
                             objc=objc, flags=[], objc_flags=[]),
                "gnu": dict(objects=gnu, flags=[]),
                "helpers": dict(flags=[], move=[],
                                bin=[p.name for p in (build / "Standard.app/Contents/MacOS/bin").iterdir()],
                                libexec=[p.name for p in (build / "Standard.app/Contents/MacOS/libexec").iterdir()
                                         if p.name not in ("Emacs.pdmp", "rcs2log")],
                                build_tools=["make-docfile", "make-fingerprint"], scripts=["rcs2log"])}
    inventory = kit["native_inventory"](tree, settings)
    config = dict(native=kit["NATIVE_FORMAT"], native_sources=inventory)
    for group, objects in (("core", core_objects), ("gnu", list(members)),
                           ("helpers", [p + ".o" for p in (*kit["PROGRAMS"], "pop")])):
        originals = kit["source_names"](config, group, objects)
        assert len(originals) == len(objects)
        if group == "core":
            for obj, source in originals.items():
                path = units / Path(obj).with_suffix(".ll")
                with path.open() as stream:
                    header = stream.readline() + stream.readline()
                program = kit["NATIVE_HEADER"] + "\n".join(kit["IMPORT"]["module_forms"](header)).encode()
                kit["check_native_header"](io.BytesIO(program), path, source)
    print("Source inventory matched", {group: len(rows) for group, rows in inventory.items()})
