"""Observe the ARM64 table itself, plus complete byte streams and GC roots."""
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from optimizer_driver import ROOT, build, run

LP = Path(sys.argv[1]).resolve(strict=True)
SOURCE = r"""
(defun change ((s str)) str
  (fold (i 0 (bytes s)) (prefix "")
    (let* ((b (byte-at s i)) (mask (logand b 7)))
      (if (= b 11) prefix
        (cat prefix
          (cond ((= b 0) "zero") ((= mask 2) "文") ((= b 7) "LONG")
                ((or (= b 13) (= b 15)) "")
                ((not (>= b 17)) "small") (else (slice s i (+ i 1)))))))))
(let* ((input (read-file (arg 0))) (kept input) (output (change input)))
  (gc) (write output) (write kept))
"""


def value(byte):
    if byte in (11, 13, 15):
        return b""
    if not byte:
        return b"zero"
    if byte % 8 == 2:
        return "文".encode()
    if byte == 7:
        return b"X"*255
    return b"small" if byte < 17 else bytes([byte])


def decode(binary, expected=value):
    blob = binary.read_bytes()
    # Locate the read-only descriptors using ADR x2,.+8 and the branch
    # spanning the table. No fixed text offsets or source names.
    adr = struct.pack("<I", 0x10000042)
    candidates = []
    start = 0
    while True:
        i = blob.find(adr, start)
        if i < 0:
            break
        start = i+4
        jump, = struct.unpack_from("<I", blob, i+4)
        if jump >> 26 == 5 and 257 <= jump % (1 << 26) <= 16641:
            candidates.append(blob[i+8:i+4+4*(jump % (1 << 26))])
    table, = candidates
    expected_offset = 1024
    for b, word in enumerate(struct.unpack_from("<256I", table)):
        if word:
            offset, count = word >> 8, word & 255
            assert offset == expected_offset and offset + count <= len(table)
            out = table[offset:offset+count]
            expected_offset += count
        else:
            out = bytes([b])
        assert out == expected(b), (b, out, expected(b))
    assert expected_offset <= len(table) <= expected_offset+3
    return len(table)


def largest(work):
    def piece(b):
        return bytes([65+(b & 1)])*255

    src = """(defun expand ((s str)) str
 (fold (i 0 (bytes s)) (out "")
   (cat out (if (= (logand (byte-at s i) 1) 0) "%s" "%s"))))
(let* ((original (read-file (arg 0))) (kept original) (out (expand original)))
 (gc) (write out) (write kept))""" % ("A"*255, "B"*255)
    exe, rows = build(LP, work, "maximum", ["--arm64"], src)
    assert rows[0]["authorized"] and decode(exe, piece) == 66304
    sequence = bytes(range(1, 256))
    for raw in (b"", sequence, sequence[::-1], b"\xff"*8192,
                *((sequence*17)[:k] for k in (1, 255, 256, 257, 4095, 4096, 4097))):
        actual = subprocess.check_output([exe, "-"], input=raw, timeout=15)
        assert actual == b"".join(map(piece, raw)) + raw
    print("maximum table 66304 bytes, 256/256 descriptors, 11/11 alias and GC checks")


def check_bytes(work):
    source = SOURCE.replace("LONG", "X"*255)
    native, rows = build(LP, work, "mapped", ["--arm64"], source)
    assert rows[0]["rule"] == "bytes.table" and rows[0]["selected"] == "table"
    assert rows[0]["inputs_checked"] == 256
    decode(native)
    reference, _ = build(LP, work, "reference", ["--arm64-reference"], source)
    disabled, rows = build(LP, work, "disabled", ["--arm64", "--disable-rule", "bytes.table"], source)
    assert not rows[0]["authorized"] and native.read_bytes() != disabled.read_bytes()
    large, rows = build(LP, work, "long", ["--arm64"], SOURCE.replace("LONG", "X"*256))
    assert not rows[0]["authorized"]
    assert subprocess.check_output([large, "-"], input=b"\x07") == b"X"*256 + b"\x07"
    whole = bytes(range(1, 256))
    data = [b"", b"\x07", b"\x0b"*255, b"\x0d\x0f", "東京 é Æ".encode(), whole, whole[::-1],
            b"\x07"*19+whole*9, b"\x02\x0b\x12"*72]
    # Every prefix of a short input, including one-byte and multi-byte
    # substitutions, must preserve the previous result and the old input.
    data += [whole[:i] for i in range(1, 33)]
    for exe in (native, reference, disabled):
        for raw in data:
            got = subprocess.run([exe, "-"], input=raw, capture_output=True, check=True, timeout=10)
            assert not got.stderr and got.stdout == b"".join(map(value, raw))+raw, (exe, raw[:20])
        nul = subprocess.run([exe, "-"], input=b"a\0b", capture_output=True)
        assert nul.returncode and b"NUL in input" in nul.stderr and not nul.stdout
    for i, (needle, replacement) in enumerate([
            ("(byte-at s i)", "(progn (print i) (byte-at s i))"),
            ("(slice s i (+ i 1))", "(slice s i (+ i 2))"),
            ("(prefix \"\")", "(prefix \"start\")"),
            ("(cat prefix", "(cat (cat prefix prefix)"),
            ("(i 0 (bytes s))", "(i 1 (bytes s))"),
            ("(mask (logand b 7))", "(mask (logand b 7)) (s \"x\")"),
    ]):
        assert source.count(needle) == 1
        _, rows = build(LP, work, f"outside{i}", ["--arm64"], source.replace(needle, replacement))
        assert not rows[0]["authorized"]
    print("byte descriptors 256/256, streams", len(data)*3, "NUL rejections 3/3, outside cases 7/7")


def mutations(work):
    original = (ROOT/"compiler/lispect.lisp").read_text()
    for i, (a, b) in enumerate([
            ('(if (ao-byte-test op l r) "true" "false")', '(if (ao-byte-test op l r) "false" "true")'),
            ("(arm-word f (+ (shl (pos offset) 8) n))", "(arm-word f (+ (shl (pos offset) 8) n 1))"),
    ]):
        assert original.count(a) == 1
        compiler = work/f"bad{i}"
        run(LP, "build", "--arm64", "-", "-o", compiler, source=original.replace(a, b))
        old = work/"old"
        old.write_bytes(b"prior")
        run(compiler, "build", "--arm64", "-", "-o", old, source=SOURCE, error="E_TRANSLATION")
        assert old.read_bytes() == b"prior"
    print("byte recognizer and encoded-length mutations rejected 2/2")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="lispect-byte-rules-") as tmp:
        check_bytes(Path(tmp))
        largest(Path(tmp))
        mutations(Path(tmp))
