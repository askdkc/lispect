"""Link already compiled Lispect preloads into a Darwin ARM64 editor.

Accept only the two-section ELN layout from compiler/emacs-macho.lisp.
The text stays in its original order. The ordinary Lispect linker resolves
page references and the import slots, then signs the complete executable.
"""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
import struct
import subprocess


def require(condition, description):
    if not condition:
        raise ValueError("invalid Lispect preload: " + description)


def pad(blob, alignment):
    blob.extend(bytes(-len(blob) % alignment))


def read(blob, offset, layout):
    return struct.unpack_from("<" + layout, blob, offset)


def cstring(blob, offset, limit):
    return blob[offset:blob.index(0, offset, limit)]


def commands(blob):
    magic, cpu, subtype, kind, count, size, flags, _ = read(blob, 0, "8I")
    require((magic, cpu, subtype, kind, count, flags) ==
            (0xFEEDFACF, 0x100000C, 0, 6, 11, 0x100085), "image header")
    require(32 + size <= 1024, "load command extent")
    at = 32
    layout = {}
    for i, expected in enumerate((25, 25, 25, 13, 12, 0x80000022, 2, 11, 27, 50, 29)):
        command, n = read(blob, at, "II")
        require(command == expected and 8 <= n <= 32 + size - at, "load command")
        if command == 25:
            name, va, vs, off, span, _, prot, sections, _ = read(blob, at + 8, "16s4Q4I")
            group = (b"__TEXT", b"__DATA", b"__LINKEDIT")[i]
            require(name.rstrip(b"\0") == group and va == off and off % 16384 == 0
                    and prot == (5, 3, 1)[i] and sections == int(i < 2)
                    and n == 72 + sections * 80 and span <= vs and off + span <= len(blob),
                    "segment")
            if sections:
                label, segment, addr, length, start = read(blob, at + 72, "16s16sQQI")
                require(label.rstrip(b"\0") == group.lower() and segment == name
                        and addr == start == (1024 if not i else off)
                        and start + length <= off + span, "section")
                layout[group] = (start, length)
            else:
                require(off + span == len(blob), "linkedit size")
                layout[group] = off
        elif command == 12:
            require(cstring(blob, at + 24, at + n) == b"/usr/lib/libSystem.B.dylib",
                    "dependency")
        elif command == 0x80000022:
            _, rebase, bind, nb, _, weak, _, lazy, _, _ = read(blob, at + 8, "10I")
            require(not (rebase or weak or lazy) and bind + nb <= len(blob), "bind extent")
            layout["bindings"] = blob[bind:bind + nb]
        elif command == 2:
            syms, nsyms, strings, length = read(blob, at + 8, "4I")
            require(syms >= layout[b"__LINKEDIT"] and syms + nsyms * 16 == strings
                    and strings + length <= len(blob), "symbol table")
            layout["symbols"] = (syms, nsyms, strings, length)
        at += n
    require(at == 32 + size, "load command size")
    return layout


def bindings(stream):
    # The writer emits one flat lookup and one DATA-segment pointer per import.
    at = 0
    while at < len(stream) and stream[at]:
        require(stream[at:at + 2] == b"\x3e\x40", "bind opcode")
        name = cstring(stream, at + 2, len(stream))
        at += len(name) + 3
        require(stream[at:at + 2] == b"\x51\x71", "bind segment")
        at += 2
        offset = 0
        for shift in range(0, 32, 7):
            octet, = read(stream, at, "B")
            at += 1
            offset |= (octet & 127) << shift
            if octet < 128:
                break
        else:
            raise ValueError("oversized preload bind offset")
        require(stream[at:at + 1] == b"\x90", "bind terminator")
        at += 1
        yield name, offset
    require(not any(stream[at:]), "trailing bind data")


class Preloads:
    def __init__(self):
        self.text = bytearray()
        self.data = bytearray()
        self.relocations = [[], []]
        self.defined = {}
        self.imports = set()
        self.units = []

    def local(self, section, offset):
        name = f"L{section}_{offset}".encode()
        self.defined[name] = section, offset
        return name

    def reference(self, section, offset):
        self.relocations[1].append((len(self.data), 14, self.local(section, offset)))
        self.data.extend(bytes(8))

    def copy_text(self, blob, start, size, data, length):
        # Align both pieces by page. B/BL within a unit and the low 12 bits
        # of ADD remain valid. Rebase ADRP only for data references.
        require(size % 4 == 0 and start + size <= data, "code extent")
        pad(self.text, 4096)
        origin = len(self.text)
        self.text.extend(bytes(start))
        self.text.extend(blob[start:start + size])
        words = memoryview(blob)[start:start + size]
        for i, (word,) in enumerate(struct.iter_unpack("<I", words)):
            if word & 0x9F000000 != 0x90000000:
                continue
            pc = start + 4 * i
            reg = word & 31
            require(reg < 31 and pc + 8 <= start + size, "page instruction")
            following, = read(blob, pc + 4, "I")
            require(following & 0xFFC003FF == 0x91000000 + 33 * reg, "ADRP without its ADD")
            delta = ((word >> 5 & 0x7FFFF) << 2) | (word >> 29 & 3)
            if delta >= 1 << 20:
                delta -= 1 << 21
            page = (pc & -4096) + (delta << 12)
            address = page + (following >> 10 & 4095)
            if start <= address < start + size:
                continue
            require(data <= address <= data + length, "data address")
            struct.pack_into("<I", self.text, origin + pc, 0x90000000 + reg)
            self.relocations[0].append((origin + pc, 61, self.local(2, len(self.data) + page - data)))
        return origin

    def add(self, name, blob):
        layout = commands(blob)
        start, size = layout[b"__TEXT"]
        data, length = layout[b"__DATA"]
        require(data + length <= layout[b"__LINKEDIT"], "overlapping data")
        pad(self.data, 4096)
        textbase = self.copy_text(blob, start, size, data, length)
        database = len(self.data)
        self.data.extend(blob[data:data + length])
        syms, count, strings, n = layout["symbols"]
        exports, needed = [], set()
        for i in range(count):
            idx, kind, section, _, value = read(blob, syms + 16 * i, "IBBHQ")
            sym = cstring(blob, strings + idx, strings + n)
            require(sym.startswith(b"_"), "symbol spelling")
            if kind == 1:
                require(section == 0 and value == 0, "undefined symbol")
                needed.add(sym)
                continue
            require(kind == 15 and section in (1, 2), "symbol class")
            if section == 1:
                require(start <= value < start + size and value % 4 == 0, "text symbol")
                offset = textbase + value
            else:
                require(data <= value <= data + length, "data symbol")
                offset = database + value - data
            exports.append((sym[1:], section, offset))
        for imported, offset in bindings(layout["bindings"]):
            require(imported in needed and imported in (b"_internal_catch", b"_internal_condition_case_n"),
                    "unsupported import")
            needed.remove(imported)
            require(offset + 8 <= length and offset % 8 == 0 and
                    blob[data + offset:data + offset + 8] == bytes(8), "import slot")
            self.relocations[1].append((database + offset, 14, imported))
            self.imports.add(imported)
        require(not needed and exports and len(exports) == len({key for key, _, _ in exports}),
                "incomplete symbol table")
        self.units.append((name, sorted(exports)))

    def directory(self):
        # Both levels are sorted for the binary searches in preload-abi.lisp.
        strings = {}
        directory = []
        for name, exports in sorted(self.units):
            for key in [symbol for symbol, _, _ in exports] + [name]:
                if key not in strings:
                    strings[key] = len(self.data)
                    self.data.extend(key + b"\0")
            pad(self.data, 8)
            directory.append((strings[name], len(self.data), len(exports)))
            for sym, section, target in exports:
                self.reference(2, strings[sym])
                self.reference(section, target)
        start = len(self.data)
        for name, table, count in directory:
            self.reference(2, name)
            self.reference(2, table)
            self.data.extend(struct.pack("<Q", count))
        self.defined[b"_lp_eln_units"] = 2, len(self.data)
        self.reference(2, start)
        self.defined[b"_lp_eln_count"] = 2, len(self.data)
        self.data.extend(struct.pack("<Q", len(directory)))

    def object(self):
        """Emit the restricted two-section object read by lk-object."""
        self.directory()
        pad(self.text, 4096)
        total = len(self.text) + len(self.data)
        require(total < 1 << 27, "linker address range")
        local = [name for name in self.defined if not name.startswith(b"_")]
        public = [name for name in self.defined if name.startswith(b"_")]
        indices = {}
        entries, strings = bytearray(), bytearray(b"\0")
        for name in local + public + sorted(self.imports):
            section, offset = self.defined.get(name, (0, 0))
            kind = 1 if not section else (31 if name.startswith(b"_") else 14)
            value = offset + (len(self.text) if section == 2 else 0)
            entries.extend(struct.pack("<IBBHQ", len(strings), kind, section, 0, value))
            strings.extend(name + b"\0")
            indices[name] = len(indices)
        pad(strings, 8)
        # Four load commands, a 32-byte header and eight bytes of padding.
        base = 400
        header = bytearray(struct.pack("<8I", 0xFEEDFACF, 0x100000C, 0, 1, 4, 360, 0, 0))
        header.extend(struct.pack("<II16s4Q4I", 25, 232, b"", 0, total, base, total, 7, 7, 2, 0))
        relocs = bytearray()
        sections = [(b"__TEXT", self.text, 0, 0x80000400), (b"__DATA", self.data, len(self.text), 0)]
        for (seg, body, addr, flags), fixes in zip(sections, self.relocations):
            position = base + total + len(relocs)
            last = len(body)
            for offset, kind, name in sorted(fixes, reverse=True):
                require(0 <= offset and offset + (8 if kind == 14 else 4) <= last, "overlapping fixups")
                relocs.extend(struct.pack("<II", offset, kind << 24 | indices[name]))
                last = offset
            header.extend(struct.pack("<16s16sQQ8I", b"__lp_eln", seg, addr, len(body),
                                      base + addr, 12, position, len(fixes), flags, 0, 0, 0))
        symoff = base + total + len(relocs)
        header.extend(struct.pack("<6I", 50, 24, 1, 851968, 851968, 0))
        header.extend(struct.pack("<6I", 2, 24, symoff, len(indices), symoff + len(entries), len(strings)))
        header.extend(struct.pack("<8I", 11, 80, 0, len(local), len(local), len(public),
                                  len(local) + len(public), len(self.imports)))
        header.extend(bytes(48))
        require(len(header) == 392, "object header")
        return b"".join((header, bytes(base - len(header)), self.text, self.data, relocs, entries, strings))


def verified(path):
    blob = path.read_bytes()
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", path], check=True)
    require(path.read_bytes() == blob, f"{path.name} changed during verification")
    return path.name.encode(), blob


def pack(cache, jobs):
    version = (cache / "captured").read_text().splitlines()[-1]
    require(version and version not in (".", "..") and Path(version).name == version, "ELN version")
    folder = cache / "native-lisp" / version / "preloaded"
    count = (len((cache / "selected.sexp").read_text().splitlines()) + 99) // 100
    expected = [f"lispect-preload-{i:03}.eln" for i in range(count)] + ["lispect-runtime.eln"]
    require(count and sorted(p.name for p in folder.glob("*.eln")) == expected, "preloaded unit set")
    preloads = Preloads()
    source = sha256()
    with ThreadPoolExecutor(jobs) as workers:
        for name, blob in workers.map(verified, [folder / f for f in expected]):
            source.update(name + b"\0" + sha256(blob).digest())
            preloads.add(name, blob)
    return preloads.object(), source.hexdigest()


def bind(path, data):
    # Only the dump reader may resolve a preload by logical file name.
    # Subsequent user ELNs still go to the ordinary dynamic loader.
    if path not in ("core/pdumper.lisp", "core/comp.lisp"):
        return data
    other = b"open_for_eln" if path == "core/pdumper.lisp" else b"close"
    replacement = b"lp_restore_eln" if other == b"open_for_eln" else b"lp_eln_close"
    for symbol, target in [(b"dynlib_sym", b"lp_eln_sym"), (b"dynlib_" + other, replacement)]:
        old = b'"@' + symbol + b'"'
        require(data.count(old) >= 2 and b'(extern ' + old in data, "loader declaration")
        data = data.replace(old, b'"@' + target + b'"')
    return data
