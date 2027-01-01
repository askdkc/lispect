"""Bind Lispect's Mach-O ARM64 objects before linking the Groonga port.

Only accept relocatable files from the direct writer. Keep code and data
unchanged. Local symbols shared between port units are made private external
and moved into the defined group, with their symbol-number relocations updated.
"""
import struct


def require(ok, message):
    if not ok:
        raise ValueError("unexpected Lispect object: " + message)


def fields(data, offset, layout):
    return struct.unpack_from("<" + layout, data, offset)


def layout(data):
    magic, cpu, abi, kind, count, size, flags, reserved = fields(data, 0, "8I")
    require((magic, cpu, abi, kind, count, flags, reserved) ==
            (0xfeedfacf, 0x100000c, 0, 1, 4, 0, 0), "Mach header")
    at = 32
    regions = []
    sections = {}
    for expected in (25, 50, 2, 11):
        tag, n = fields(data, at, "2I")
        require(tag == expected and n >= 8 and at + n <= 32 + size <= len(data), "load commands")
        if tag == 25:
            nsec, = fields(data, at + 64, "I")
            require(72 + 80 * nsec == n, "segment size")
            for i in range(nsec):
                name, seg, addr, span, off, align, rel, nr = fields(data, at + 72 + 80*i, "16s16sQQ4I")
                require(off >= 32 + size and off + span <= len(data), "section extent")
                if nr:
                    require(rel >= 32 + size and rel + 8*nr <= len(data), "relocations")
                    regions.append((rel, nr, span))
                sections[i+1] = (name.rstrip(b"\0"), addr, span)
        elif tag == 2:
            syms, total, strings, length = fields(data, at + 8, "4I")
            require(n == 24 and syms >= 32 + size and syms + 16*total == strings
                    and strings + length == len(data), "symbol table")
        elif tag == 11:
            dy = at
            a, local, b, defined, c, undef, *unused = fields(data, at + 8, "18I")
            require(n == 80 and (a, b, c, c + undef) == (0, local, local + defined, total)
                    and not any(unused), "symbol groups")
        at += n
    require(at == 32 + size and all(rel + 8*nr <= syms for rel, nr, _ in regions),
            "relocation region")
    return syms, total, strings, dy, local, defined, regions, sections


def bind(blob, *, imports=None, definitions=None, shared=None):
    """Resolve named edges in a copy of a single unlinked object."""
    imports, definitions, shared = imports or {}, definitions or {}, shared or {}
    wanted = set(imports) | set(definitions) | set(shared)
    require(len(wanted) == len(imports) + len(definitions) + len(shared), "duplicate binding")
    syms, total, strings, dy, local, defined, regions, sections = layout(blob)
    data = bytearray(blob)
    found = set()
    public = []
    edits = []
    names = []
    for i in range(total):
        off = syms + 16*i
        idx, kind, section, desc, value = fields(blob, off, "IBBHQ")
        start = strings + idx
        require(strings < start < len(blob) and blob[start-1] == 0, "symbol name")
        end = blob.index(0, start)
        name = blob[start:end].decode()
        names.append(name)
        if name not in wanted:
            continue
        require(name not in found, "multiple definitions of " + name)
        found.add(name)
        if name in imports:
            require(i >= local + defined and (kind, section, value) == (1, 0, 0), "import " + name)
            edits.append((start, end, imports[name]))
        else:
            require(section in sections, "section for " + name)
            label, base, span = sections[section]
            require(base <= value < base + span, "location for " + name)
            if name in definitions:
                require(local <= i < local + defined and kind == 15, "definition " + name)
                edits.append((start, end, definitions[name]))
                data[off+4] = 0x1f  # N_PEXT | N_EXT | N_SECT
            else:
                require(i < local and kind == 14 and label == shared[name], "local " + name)
                data[off+4] = 0x1f
                public.append(i)
    require(found == wanted, "missing symbols " + str(wanted - found))
    for start, end, new in edits:
        require(len(new.encode()) == end-start and new not in names and "\0" not in new, "rename " + new)
        data[start:end] = new.encode()
    if public:
        order = [i for i in range(local) if i not in public] + public
        renumber = {old: new for new, old in enumerate(order)}
        original = data[syms:syms+16*local]
        for old, new in renumber.items():
            data[syms+16*new:syms+16*(new+1)] = original[16*old:16*(old+1)]
        struct.pack_into("<III", data, dy+12, local-len(public), local-len(public), defined+len(public))
        for at, count, span in regions:
            for off in range(at, at + count*8, 8):
                address, r = fields(blob, off, "II")
                require(address < span, "relocation address")
                if r & 0x08000000 and (r >> 28) != 10:
                    index = r & 0xffffff
                    require(index < total, "relocation symbol index")
                    if index < local:
                        struct.pack_into("<I", data, off+4, (r & 0xff000000) | renumber[index])
    return bytes(data)


def logger(blob):
    # The private selection guard needs the current callback and sink.
    # Keep the public variadic writer and all its formatting effects intact.
    return bind(blob, shared={"_current_query_logger": b"__data",
                              "_default_query_logger_log": b"__text",
                              "_default_query_logger_output": b"__lp_zero"})


# No additional public ABI. The original exported entry points are kept.
# Only the given call sites in Groonga's own relocatable inputs opt in.
IMPORTS = {
    'proc_select.cpp.o': 'plugin_command_create',
    'proc.c.o': 'load_internal',
    'db.c.o': 'ii_column_update',
    'tokenizers.c.o': 'charlen_',
    'normalizer.c.o': 'charlen_',
}

INDEX_HELPERS = (
    '__ZL8array_atP8_grn_ctxP7_grn_iij',
    '__ZL22grn_ii_select_data_finP8_grn_ctxP18grn_ii_select_data',
    '__ZL23grn_ii_select_data_initP8_grn_ctxP18grn_ii_select_dataP18_grn_select_optarg',
    '__ZL35grn_ii_select_data_init_token_infosP8_grn_ctxP18grn_ii_select_dataPKc',
    '__ZL27grn_ii_builder_buffer_flushP8_grn_ctxP21grn_ii_builder_buffer',
)


def prepare(name, blob):
    if name == 'logger.c.o':
        return logger(blob)
    if name == 'ii.cpp.o':
        return bind(blob, shared={key: b'__text' for key in INDEX_HELPERS})
    if name in IMPORTS:
        suffix = IMPORTS[name]
        return bind(blob, imports={'_grn_' + suffix: '_lsp_' + suffix})
    raise ValueError('unknown module ' + name)
