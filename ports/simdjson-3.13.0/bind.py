"""Link the simdjson 3.13 ARM64 dispatch slots with Lispect's optional array port.

Only the two pinned vtables in a relocatable object are eligible. Leave the
original implementations and every direct call intact, including the ordinary
single-buffer parser used for all fallback paths. No C++ rebuild is needed.
"""
import struct

IMPL = "__ZTVN8simdjson5arm6414implementationE"
DOM = "__ZTVN8simdjson5arm6425dom_parser_implementationE"
SLOTS = (
    (IMPL, 6, "__ZNK8simdjson5arm6414implementation6minifyEPKhmPhRm", "_lp_json_minify"),
    (IMPL, 7, "__ZNK8simdjson5arm6414implementation13validate_utf8EPKcm", "_lp_json_utf8"),
    (DOM, 2, "__ZN8simdjson5arm6425dom_parser_implementation5parseEPKhmRNS_3dom8documentE", "_lp_json_parse"),
    (DOM, 3, "__ZN8simdjson5arm6425dom_parser_implementation6stage1EPKhmNS_11stage1_modeE", "_lp_json_stage1"),
    (DOM, 6, "__ZNK8simdjson5arm6425dom_parser_implementation12parse_stringEPKhPhb", "_lp_json_unescape"),
)


def check(ok):
    if not ok:
        raise ValueError("expected the pinned simdjson 3.13.0 Darwin ARM64 object")


def bind(data):
    def at(offset, fmt):
        return struct.unpack_from("<" + fmt, data, offset)

    magic, cpu, abi, filetype, ncmd, size, flags, reserved = at(0, "8I")
    check((magic, cpu, abi, filetype, reserved) == (0xfeedfacf, 0x100000c, 0, 1, 0))
    check(flags in (0, 0x2000) and ncmd in (4, 5) and 32 + size <= len(data))
    commands = {}
    pos = 32
    for _ in range(ncmd):
        op, length = at(pos, "II")
        check(op not in commands and length >= 8 and pos + length <= 32 + size)
        commands[op] = pos
        pos += length
    check(pos == 32 + size and set(commands) in ({25, 50, 2, 11}, {25, 50, 46, 2, 11}))
    seg, sym, dyn = (commands[n] for n in (25, 2, 11))
    syms, count, strings, size_str = at(sym + 8, "4I")
    first, nundef = at(dyn + 24, "II")
    check(first + nundef == count and strings == syms + 16 * count and
          strings + size_str == len(data) and 32 + size <= syms and count < 0xfffff0)
    nsect, = at(seg + 64, "I")
    check(at(seg + 4, "I")[0] == 72 + nsect * 80)
    sections = {}
    for i in range(nsect):
        name, segment, addr, length, off, _, rel, nr = at(seg + 72 + 80 * i, "16s16sQQ4I")
        sections[i + 1] = (segment.rstrip(b"\0"), name.rstrip(b"\0"), addr, length, off, rel, nr)
    wanted = {name for table, _, impl, target in SLOTS for name in (table, impl, target)}
    symbols = {}
    for i in range(count):
        key, kind, section, _, value = at(syms + 16 * i, "IBBHQ")
        check(key < size_str)
        label = data[strings + key:data.index(b"\0", strings + key)].decode()
        if label in wanted:
            check(label not in symbols and kind == 15 and section in sections)
            symbols[label] = (i, section, value)
    result = bytearray(data[:strings])
    names = bytearray(data[strings:])
    for i, (table, slot, impl, target) in enumerate(SLOTS):
        check(table in symbols and impl in symbols and target not in symbols)
        index, text, _ = symbols[impl]
        _, section, address = symbols[table]
        segname, name, addr, length, off, rel, nr = sections[section]
        check(sections[text][:2] == (b"__TEXT", b"__text") and segname == b"__DATA"
              and name in (b"__data", b"__const") and off + length <= syms
              and off >= 32 + size and rel >= 32 + size and rel + nr * 8 <= syms)
        delta = address - addr + slot * 8
        check(0 <= delta <= length - 8 and delta % 8 == 0 and at(off + delta, "Q") == (0,))
        loc = [p for p in range(rel, rel + 8 * nr, 8) if at(p, "I") == (delta,)]
        check(len(loc) == 1 and at(loc[0] + 4, "I") == (0x0e000000 | index,))
        struct.pack_into("<I", result, loc[0] + 4, 0x0e000000 | (count + i))
        result.extend(struct.pack("<IBBHQ", len(names), 1, 0, 0, 0))
        names.extend(target.encode() + b"\0")
    names.extend(b"\0" * (-len(names) % 8))
    struct.pack_into("<3I", result, sym + 12, count + len(SLOTS), len(result), len(names))
    struct.pack_into("<I", result, dyn + 28, nundef + len(SLOTS))
    result.extend(names)
    return bytes(result)
