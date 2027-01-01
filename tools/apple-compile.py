"""Compile C, C++, Objective-C, Swift, LLVM or Lispect native IR for macOS."""
import argparse
import json
import os
import re
import struct
from pathlib import Path
import platform
import runpy
import subprocess
import sys
import tempfile

CXX_SUFFIXES = {".C", ".cc", ".cpp", ".cxx", ".c++"}
C_FAMILY = CXX_SUFFIXES | {".c"}

ROOT = Path(__file__).resolve().parents[1]
NATIVE = runpy.run_path(str(ROOT / "tools/native-unit.py"))


def native_compiler(work):
    if not (ROOT / "lispect").is_file():
        target = "target/arm64/lispect-unit"
        executable = ROOT / target
        # Match the direct C-family driver. A source edit still goes
        # through Make, including changes to the bootstrap and dialects.
        if os.access(executable, os.X_OK) and not os.environ.get("LISPECT_PREBUILT"):
            stamp = executable.stat().st_mtime_ns
            inputs = [ROOT / "Makefile", executable.with_name("lispect")]
            for directory in ("compiler", "bootstrap", "runtime"):
                inputs.extend((ROOT / directory).glob("*.lisp"))
            if all(p.is_file() and p.stat().st_mtime_ns <= stamp for p in inputs):
                return executable
        subprocess.run(["make", "-s", target], cwd=ROOT, check=True)
        return ROOT / target

    # The installed distribution can be read-only. Use its signed compiler
    # to build the same native frontend as the Makefile in private storage.
    src = ROOT / "compiler"
    compiler = work / "lispect-unit"
    source, main, _ = (src / "lispect.lisp").read_bytes().rpartition(b"\n(main)")
    if not main:
        raise ValueError("missing Lispect compiler entry point")
    source += b"\n"
    for name in ("llvm-import", "native-ir", "ir-rewrite", "ir-arm64", "emacs-import", "emacs-unit",
                 "emacs-macho", "emacs-object", "emacs-asm", "emacs-stack-validation"):
        source += (src / f"{name}.lisp").read_bytes()
    emitter, entry, _ = (src / "emacs-ssa-arm64.lisp").read_bytes().rpartition(b"\n(ea-main)")
    if not entry:
        raise ValueError("missing ARM64 object emitter entry point")
    linker, entry, _ = (src / "emacs-link.lisp").read_bytes().rpartition(b"\n(lk-main)")
    if not entry:
        raise ValueError("missing Mach-O linker entry point")
    source += emitter + b"\n" + linker + b"\n"
    for name in ("ir-c-family", "ir-c-reductions", "ir-c-words", "ir-c-effects", "ir-c-loops", "ir-cli"):
        source += (src / f"{name}.lisp").read_bytes()
    subprocess.run([ROOT / "lispect", "build", "--arm64", "-", "-o", compiler],
                   input=source, check=True)
    return compiler


def llvm_octets(value):
    """Decode the byte-string spelling validated by the IR checker."""
    return re.sub(rb"\\(\\|[0-9A-Fa-f]{2})",
                  lambda m: b"\\" if m[1] == b"\\" else bytes([int(m[1], 16)]),
                  value.encode("ascii"))


def arm64_object(packet):
    """Pack Lispect's resolved instruction words into a Darwin MH_OBJECT."""
    text = bytearray()
    names = bytearray(b"\0")
    symbols = bytearray()
    indices = {}
    fixes = []
    definitions = []
    constants = []
    reloc_types = {"call": 0x2d000000, "page": 0x3d000000, "pageoff": 0x4c000000}
    base = 0
    reflection = None
    entry = "swift-entry" in packet.splitlines()

    def symbol(name, offset, section=1, kind=0x0f, desc=0):
        if name in indices or not re.fullmatch(r"[-a-zA-Z0-9_.$]+", name):
            raise ValueError(f"invalid or duplicate Darwin symbol: {name}")
        indices[name] = len(indices)
        symbols.extend(struct.pack("<IBBHQ", len(names), kind, section, desc, offset))
        names.extend(b"_" + name.encode("ascii") + b"\0")

    def spelling(raw):
        if not raw.startswith("@"):
            raise ValueError("invalid native symbol")
        name = raw[1:]
        return name[1:-1] if name.startswith('"') and name.endswith('"') else name

    for row in packet.splitlines():
        if row == "swift-entry":
            continue
        if row.startswith("reflection "):
            reflection = int(row.split()[1])
            continue
        kind, _, payload = row.partition(" ")
        if kind in reloc_types:
            pc, target = payload.split(" ", 1)
            fixes.append((base + 4 * int(pc), spelling(json.loads(target)), reloc_types[kind]))
            continue
        if kind == "bytes":
            raw, end = json.JSONDecoder().raw_decode(payload)
            constants.append((spelling(raw), llvm_octets(json.loads(payload[end:]))))
            continue
        if kind in ("local", "weak"):
            row = payload
        raw, end = json.JSONDecoder().raw_decode(row)
        base = len(text)
        definitions.append((spelling(raw), base, kind == "local", kind == "weak"))
        for word in row[end:].split():
            text.extend(struct.pack("<I", int(word)))
    if not text:
        raise ValueError("empty ARM64 code")
    sections = [(b"__text", 0, len(text), 2, 0x80000400)]
    # LC_DYSYMTAB partitions symbols into local, defined and undefined.
    if entry:
        symbols.extend(struct.pack("<IBBHQ", len(names), 0x0e, 2, 0x20, len(text)))
        names.extend(b"l_entry_point\0")
        indices["local:entry"] = 0
        sections.append((b"__swift5_entry", len(text), 8, 2, 0x10000000))
        text.extend(bytes(8))
    for name, address, local, weak in definitions:
        if local:
            symbol(name, address, kind=0x0e)
    if constants:
        start = len(text)
        for name, data in constants:
            symbol(name, len(text), len(sections) + 1, 0x0e)
            text.extend(data)
        sections.append((b"__const", start, len(text) - start, 0, 0))
    local_count = len(indices)
    for name, address, local, weak in definitions:
        if not local:
            symbol(name, address, desc=0xc0 if weak else 0)
    if entry and "main" not in indices:
        raise ValueError("Swift entry requires main")
    if reflection is not None:
        sections.append((b"__const", len(text), 2, 1, 0))
        symbol("__swift_reflection_version", len(text), len(sections), 0x1f, 0xa0)
        text.extend(struct.pack("<H", reflection))

    # One segment, LC_BUILD_VERSION, LC_SYMTAB and LC_DYSYMTAB.
    segment_size = 72 + 80 * len(sections)
    commands = segment_size + 24 + 24 + 80
    start = 32 + commands
    reloff = (start + len(text) + 7) & ~7
    defined = len(indices)
    relocations = bytearray()
    for offset, target, relocation in reversed(fixes):
        if target not in indices:
            symbol(target, 0, 0, 1)
        relocations.extend(struct.pack("<II", offset, relocation | indices[target]))
    if entry:
        # The first field is a signed offset from l_entry_point to _main.
        relocations.extend(struct.pack("<4I", 0, 0x1c000000, 0, 0x0c000000 | indices["main"]))
    symoff = reloff + len(relocations)
    count = len(indices)
    header = struct.pack("<8I", 0xfeedfacf, 0x100000c, 0, 1, 4, commands, 0, 0)
    segment = struct.pack("<II16s4Q4I", 0x19, segment_size, b"", 0, len(text),
                          start, len(text), 7, 7, len(sections), 0)
    for name, addr, size, align, flags in sections:
        offset, nreloc = 0, 0
        if name == b"__text" and fixes:
            offset, nreloc = reloff, len(fixes)
        elif name == b"__swift5_entry":
            offset, nreloc = reloff + 8 * len(fixes), 2
        segment += struct.pack("<16s16sQQ8I", name, b"__TEXT", addr, size, start + addr,
                               align, offset, nreloc, flags, 0, 0, 0)
    version = struct.pack("<6I", 0x32, 24, 1, 13 << 16, 0, 0)
    symtab = struct.pack("<6I", 2, 24, symoff, count, symoff + len(symbols), len(names))
    dynamic = struct.pack("<20I", 0xb, 80, 0, local_count, local_count, defined - local_count,
                          defined, count - defined, *([0] * 12))
    image = (header + segment + version + symtab + dynamic + text).ljust(reloff, b"\0")
    return image + relocations + symbols + names


def c_frontend(source, standard, includes, defines, output):
    cxx = source.suffix in CXX_SUFFIXES
    driver, language, default = ("clang++", "c++", "c++17") if cxx else ("clang", "c", "c17")
    command = ["-x", language, "-std=" + (standard or default), "-O2"]
    command.extend("-I" + path for path in includes)
    command.extend("-D" + macro for macro in defines)
    return NATIVE["clang_ir_command"](driver, command, source, output)


def swift_object(source, work, compiler, obj):
    """Keep ownership SSA for direct library compilation on Apple silicon."""
    sil = runpy.run_path(str(ROOT / "tools/swift-ownership.py"))
    intermediate = work / "input.sil"
    # This is a single-file, non-linking job. Supply the driver's SDK
    # explicitly so we can start the frontend directly.
    sdk = os.environ.get("SDKROOT")
    if not sdk or not Path(sdk).is_absolute():
        sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
    cmd = ["swiftc", "-frontend", "-sdk", sdk, "-O", "-parse-as-library", "-module-name", "main",
           "-sil-stop-optzns-before-lowering-ownership", "-sil-ownership-verify-all",
           "-emit-sil", source, "-o", intermediate]
    subprocess.run(cmd, check=True)
    try:
        program, _ = sil["lower"](intermediate.read_text())
    except sil["UnsupportedSIL"]:
        # Keep the Swift frontend's ownership operations intact. Lower
        # the already parsed module once, without recompiling the source.
        return intermediate
    subprocess.run([compiler, "--unit", "-", obj], input=program, check=True)
    return None


def compile_apple(source, output, frameworks, object_only, direct, emit_ir,
                  standard=None, includes=(), defines=(), llvm=False):
    if (platform.system(), platform.machine()) != ("Darwin", "arm64"):
        raise ValueError("this compiler requires Apple silicon macOS")
    ir_source = source.suffix in (".ll", ".lir")
    c_family = source.suffix in C_FAMILY
    direct = (direct or ir_source or c_family or source.suffix == ".m") and not llvm
    if not source.is_file() or source.suffix not in C_FAMILY | {".m", ".swift", ".ll", ".lir"}:
        raise ValueError(f"expected a C, C++, Objective-C, Swift or IR source file: {source}")
    if output.is_symlink() or (output.exists() and (not output.is_file() or output.samefile(source))):
        raise ValueError(f"invalid output: {output}")

    swift = source.suffix == ".swift"
    with tempfile.TemporaryDirectory(prefix=".lispect-apple-", dir=output.parent) as tmp:
        work = Path(tmp)
        original = work / "input.ll"
        lowered = work / "native.ll"
        obj = work / "native.o"
        exe = work / "program"
        compiler = native_compiler(work)
        if not ir_source:
            if c_family:
                frontend = c_frontend(source, standard, includes, defines, original)
            elif swift:
                frontend = ["swiftc", "-O", "-emit-ir"]
                if direct and object_only:
                    frontend.append("-parse-as-library")
                    # Non-reference inputs keep the one-pass scalar route.
                    # Only typed SIL, never the source hint, can authorize
                    # removing a copy, destroy or call.
                    if b"AnyObject" in source.read_bytes():
                        source = swift_object(source, work, compiler, obj)
                        if source is None:
                            obj.replace(output)
                            return
                        frontend.extend(["-module-name", "main", "-Xfrontend", "-sil-ownership-verify-all"])
                frontend.extend([source, "-o", original])
            else:
                frontend = NATIVE["clang_ir_command"]("clang", ["-O2", "-fobjc-arc"], source, original)
            subprocess.run(frontend, check=True)
        if source.suffix == ".lir":
            program = source.read_bytes()
            if llvm:
                ir = NATIVE["checked_llvm"](compiler, program)
        else:
            program, _, ir = NATIVE["import_native"](compiler, (source if ir_source else original).read_bytes(), source)
        if emit_ir:
            (work / "module.lir").write_bytes(program)
            (work / "module.lir").replace(output)
            return
        # Native Darwin modules use the same checked SSA pipeline and
        # Mach-O writer as the editor, including when replaying saved IR.
        declared = re.search(rb'^\(source-file "(.*)"\)$', program, re.MULTILINE) if ir_source else None
        suffix = Path(declared[1].decode()).suffix if declared else source.suffix
        darwin = suffix in C_FAMILY | {".m"}
        if direct and darwin:
            subprocess.run([compiler, "--unit", "-", obj], input=program, check=True)
        elif direct:
            packet = subprocess.check_output([compiler, "--arm64"], input=program)
            obj.write_bytes(arm64_object(packet.decode()))
        else:
            lowered.write_text(ir)
            # Clang lowers the ARC noop.use intrinsics in its optimization pipeline.
            flags = [] if swift else ["-O2"]
            if source.suffix == ".m":
                flags.append("-fobjc-arc")
            subprocess.run([*NATIVE["llvm_object_command"](flags), lowered, "-o", obj], check=True)
        if object_only:
            obj.replace(output)
            return
        link = ["swiftc"] if swift else ["clang", "-fobjc-arc", "-framework", "Foundation"]
        if (ir_source or c_family) and suffix != ".m":
            link = ["clang++" if suffix in CXX_SUFFIXES else "clang"]
        for name in frameworks:
            link.extend(["-framework", name])
        subprocess.run([*link, obj, "-o", exe], check=True)
        exe.replace(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(prog="lispect compile", description=__doc__)
    parser.add_argument("source", type=Path, metavar="FILE.c|FILE.cpp|FILE.m|FILE.swift|FILE.ll|FILE.lir")
    parser.add_argument("-o", type=Path, required=True, metavar="OUTPUT")
    parser.add_argument("-std", "--std", help="Clang language standard (default c17 or c++17)")
    parser.add_argument("-I", dest="includes", action="append", default=[], metavar="DIR")
    parser.add_argument("-D", dest="defines", action="append", default=[], metavar="MACRO[=VALUE]")
    parser.add_argument("-framework", action="append", default=[], metavar="NAME")
    parser.add_argument("--no-clang", action="store_true",
                        help="require the Lispect source frontend and Mach-O linker (C, Objective-C, C++)")
    parser.add_argument("--no-clang-opt", action="store_true",
                        help="use the direct C-family driver with Clang optimization passes disabled")
    parser.add_argument("--emit-ir", action="store_true", help="write checked native-module S-expressions")
    backend = parser.add_mutually_exclusive_group()
    backend.add_argument("--llvm", action="store_true", help="compile checked, guarded IR with LLVM")
    backend.add_argument("--arm64", action="store_true", help="use Lispect ARM64 instruction selection")
    parser.add_argument("-c", action="store_true", help="emit a Mach-O object without linking")
    args = parser.parse_args()
    if args.no_clang:
        parser.error("--no-clang requires C, Objective-C or C++ input without --llvm")
    if args.no_clang_opt:
        parser.error("--no-clang-opt is available in the direct C-family driver without --llvm")
    if (args.std or args.includes or args.defines) and args.source.suffix not in C_FAMILY:
        parser.error("-std, -I and -D require C or C++ input")
    if args.emit_ir and (args.c or args.arm64 or args.framework or args.source.suffix == ".lir"):
        parser.error("--emit-ir requires a source file without code generation flags")
    if args.c and args.framework:
        parser.error("-framework requires linking")
    try:
        compile_apple(args.source.absolute(), args.o.absolute(), args.framework, args.c, args.arm64, args.emit_ir,
                      args.std, args.includes, args.defines, args.llvm)
    except (OSError, ValueError) as exc:
        sys.exit(f"lispect: {exc}")
    except subprocess.CalledProcessError as exc:
        sys.exit(f"lispect: {Path(exc.cmd[0]).name} failed (exit {exc.returncode})")
