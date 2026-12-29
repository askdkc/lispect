"""Replay printed Emacs 31 initialization packets through Lispect in RAM.

Usage: python3 -B tests/emacs-initializers.py /path/to/Resources/lisp
Append /path/to/emacs-source to check grouped ELN code with Clang in RAM.
This is a compiler regression corpus, not the build's authoritative capture.
Only the byte compiler knows actual vector lengths and top-level boundaries.
"""
from collections import Counter
import os
from pathlib import Path
import re
import runpy
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
KIT = runpy.run_path(str(ROOT / "tools/emacs-kit.py"))
PREFIX = re.compile(rb'\n(\((?:defvar|defconst) [^ \n]+ )?\(byte-code "((?:[^"\\]|\\.)*)" \[', re.S)
END = re.compile(rb'\] ([0-9]+)\)(?=\n|#@|\Z)')
VARIABLE_END = re.compile(rb'\] ([0-9]+)\)(?: (?:\(#\$ \. -?\d+\)|"(?:[^"\\]|\\.)*"))?\)(?=\n|#@|\Z)', re.S)
TABLE = re.compile(rb'#s\(hash-table test (?:eq|equal|eql) data \(([^()]+)\)\)')


def unescape(match):
    raw = match[1]
    if raw.isdigit():
        return bytes([int(raw, 8)])
    return {b'n': b'\n', b'r': b'\r', b't': b'\t', b'f': b'\f',
            b'"': b'"', b'\\': b'\\'}[raw]


def layout(code, part):
    # Conservative index ceiling for this printed-corpus test. Production
    # uses the exact length before the vector is printed (library-capture.el).
    if 183 not in code:
        return "65536"
    tables = iter(TABLE.findall(part))
    rows = []
    i = 0
    while i < len(code):
        op = code[i]
        if op == 183:
            index = code[i-1]-192 if code[i-1] >= 192 else code[i-2]+256*code[i-1]
            destinations = sorted(set(map(int, next(tables).split()[1::2])))
            rows.append(" ".join(map(str, [index, *destinations])))
        i += 1
        if (op < 48 and op % 8 == 7) or 129 <= op <= 134 or op in (49, 50, 179):
            i += 2
        elif (op < 48 and op % 8 == 6) or op in (175, 176, 177, 178, 182):
            i += 1
    return "(65536 (" + ") (".join(rows) + "))" if rows else "65536"


LAMBDA = re.compile(rb'#\[([0-9]+) "((?:[^"\\]|\\.)*)" \[', re.S)
LAMBDA_TAIL = re.compile(rb' ([0-9]+)(?: (nil|"(?:[^"\\]|\\.)*"|\(#\$ \. -?\d+\))'
                         rb'(?: (nil|"(?:[^"\\]|\\.)*"|\(byte-code "((?:[^"\\]|\\.)*)" '
                         rb'(\[.*\]) ([0-9]+)\)))?)?', re.S)


def delimiters(data, start):
    i = start
    while i < len(data):
        if data[i] == 34:
            i += 1
            while i < len(data) and data[i] != 34:
                i += 1 + (data[i] == 92)
        elif data[i] == 92:
            i += 1
        elif data[i] in b"[]()":
            yield i, data[i]
        i += 1


def closed_samples(vector):
    # Printed data lacks the compiler's identity table. Replay candidates
    # individually in a synthetic single-slot pool, never patch source data.
    stack = []
    pairs = {}
    for i, ch in delimiters(vector, 0):
        if ch in b"[(":
            stack.append(i)
            continue
        if not stack:
            return
        start = stack.pop()
        pairs[start] = i
        if len(stack) != 1 or ch != 93 or vector[start-1:start] != b"#":
            continue
        fn = LAMBDA.match(vector, start-1)
        if not fn:
            continue
        end = pairs[fn.end()-1]
        tail = LAMBDA_TAIL.fullmatch(vector, end+1, i)
        pool = vector[fn.end()-1:end+1]
        if not tail:
            continue
        code = re.sub(rb'\\([0-7]{1,3}|.)', unescape, fn[2], flags=re.S)
        captures = 0
        for symbol in pool[1:-1].split():
            if symbol != f"V{captures}".encode():
                break
            captures += 1
        doc = "3" if tail[4] is not None else "2" if tail[3] else str(int(bool(tail[2])))
        if captures:
            doc += f":{captures}"
        fields = ["1" if captures else "0", fn[1].decode(), doc, layout(code, pool),
                  tail[1].decode(), *map(str, code)]
        if tail[4] is not None:
            prompt = re.sub(rb'\\([0-7]{1,3}|.)', unescape, tail[4], flags=re.S)
            fields.extend(["|", layout(prompt, tail[5]), tail[6].decode(), *map(str, prompt)])
        yield captures, " ".join(fields)


def check_relocations(data):
    # Mirror Emacs's load_comp_unit: the persistent array starts with t
    # and a mutable vector, followed by lambda placeholders and symbols.
    sizes = {name: int(n) for name, n in re.findall(rb"^#define LP_(\w+) (\d+)$", data, re.M)}
    length, raw = re.search(rb'text_data_reloc_blob=\{(\d+),"([^"]*)"\}', data).groups()
    assert int(length) == len(raw) + 1
    slots, tail = re.fullmatch(rb"\[t \[([^]]*)\] ([^]]*)\]", raw).groups()
    assert slots.split() == [b"nil"] * sizes[b"SLOTS"]
    base = sizes[b"SYMBOL_BASE"]
    assert base >= 2 and tail.split()[:base-2] == [b"nil"] * (base-2)
    symbols = tail.split()[base-2:]
    assert len(symbols) == len(set(symbols)) == sizes[b"SYMBOLS"]
    assert all(re.fullmatch(rb"[A-Za-z_][A-Za-z_0-9-]*", s) for s in symbols)
    assert int(re.search(rb"V d_reloc\[(\d+)\]", data)[1]) == base + len(symbols)
    assert all(int(i) < len(symbols) for i in re.findall(rb"LP_SYMBOL\((\d+)\)", data))
    assert all(int(i) < sizes[b"SLOTS"] for i in re.findall(rb"LP_CONST\((\d+)\)", data))
    flags = int(re.search(rb"unsigned char dynamic_slot\[(\d+)\]", data)[1])
    assert all(int(i) < flags for i in re.findall(rb"dynamic_slot\[(\d+)\]", data)[1:])
    assert all(2 <= int(i) < base for i in re.findall(rb"SUBR\(1040,FIX\((\d+)\)", data))


def check_c(preamble, packets, source):
    """Exercise complete ELN translation units without linking or starting Emacs."""
    clang = Path("/Library/Developer/CommandLineTools/usr/bin/clang")
    env = dict(os.environ, TMPDIR="/nonexistent", CLANG_MODULE_CACHE_PATH="/nonexistent")
    env.setdefault("SDKROOT", "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk")
    command = [clang if clang.is_file() else "clang", "-arch", "arm64", "-std=c11",
               "-fno-crash-diagnostics", "-fno-modules", "-fno-strict-aliasing",
               "-mcpu=native", "-fsyntax-only", "-x", "c", "-"]
    sbcl = ["sbcl", "--noinform", "--no-sysinit", "--no-userinit", "--script", "/dev/stdin", source]
    host = preamble + '''
(let ((*standard-output* (make-broadcast-stream))) (load "tests/emacs-elisp-ir.cl"))
(load-range "lispect" "dt-int " "dt-output ")
(defun check-batch (text n cut)
  (let* ((abi (en-layout (test-profile cut)))
         (stats (node ""))
         (code (en-unit (em-ir-convert text t) t stats abi (node ""))))
    (assert (= n (parse-integer (get stats 2))))
    (assert (equal code (en-unit text t (node "") abi (node ""))))
    (format t "~D~%" (length code))
    (write-string code)))
'''
    def check(script, labels):
        raw = subprocess.check_output(sbcl, input=(host + script).encode(), cwd=ROOT)
        start = 0
        for label in labels:
            end = raw.index(b"\n", start)
            size = int(raw[start:end])
            start = end + 1
            data = raw[start:start+size]
            assert len(data) == size and b"V top_level_run(" in data
            check_relocations(data)
            assert b"POOL+" not in data and b"POOL[" not in data and b"k[-1]" not in data
            assert b"BASE(" not in data and b"__builtin_memcmp" not in data
            assert b"if(!ISVEC(pool)||F1(1257,pool)!=FIX(LP_SLOTS)||i>=LP_SLOTS)" in data
            result = subprocess.run(command, input=data, env=env, capture_output=True)
            if result.returncode:
                raise AssertionError(f"{label}: {result.stderr.decode(errors='replace')[:1800]}")
            if label == "editor":
                assert b"lp_positive(" in data and b"F3(1262,needle,file,NIL)" in data
                for kind, limit in ((b"LP_CONST", b"LP_SLOTS"), (b"LP_SYMBOL", b"LP_SYMBOLS")):
                    bad, hits = re.subn(kind + rb"\(\d+\)", kind + b"(" + limit + b")", data, count=1)
                    assert hits == 1
                    rejected = subprocess.run(command, input=bad, env=env, capture_output=True)
                    assert rejected.returncode and b"negative" in rejected.stderr
            if label == "sequences":
                assert data.count(b"R(1248,V(*)(V,V,V,V,V,V,V))") == 2
                assert b"F3(1232," in data and b"F1(1361," in data and b"F1(1360," in data
            start += size
        assert start == len(raw)

    check('''(let ((*eln-mode* "eln-strict"))
  (dolist (cut '(0 88)) (check-batch (em-editor-program (second sb-ext:*posix-argv*)) 9 cut))
  (let ((text (read-file "tests/emacs-native.el")))
    (check-batch text (size (em-forms text)) 88)))''',
          ["editor", "editor with D-Bus", "sequences"])
    # Match the production limit of 100 functions per unit. Bound the
    # in-memory output retained between the two compiler processes.
    total = 0
    for base in range(0, len(packets), 1200):
        group = packets[base:base+1200]
        script = '''
(with-input-from-string (in "''' + "\n".join(group) + '''")
  (loop for unit from ''' + str(base // 100) + ''' for forms =
    (loop for slot below 100 for line = (read-line in nil) while line
          for expr = (lower-init-packet line)
          do (assert (not (begins expr "host-")))
          collect (format nil "(defun lispect--init-~D-~D (lp-pool) ~A)" unit slot expr))
    while forms do
      (check-batch (format nil ";;; -*- lexical-binding: t; -*-~%~{~A~%~}" forms)
                   (length forms) (if (oddp unit) 88 0))))
'''
        labels = [f"packets starting at {base+i}" for i in range(0, len(group), 100)]
        check(script, labels)
        total += len(labels)
    print(f"Clang checked {total} initializer units and both editor layouts without linking")


def replay(lib, source=None):
    counts = Counter()
    packets = []
    for path in sorted(lib.rglob("*.elc")):
        raw = path.read_bytes()
        for start in PREFIX.finditer(raw):
            end = (VARIABLE_END if start[1] else END).search(raw, start.end())
            assert end, path
            part = raw[start.start():end.end()]
            stub = KIT["packet_stub"](part, 2000, 99)
            assert len(stub) == len(part) and stub[start.end()-start.start()-1:] == part[start.end()-start.start()-1:]
            code = re.sub(rb'\\([0-7]{1,3}|.)', unescape, start[2], flags=re.S)
            fields = [layout(code, part), end[1].decode(), *map(str, code)]
            packets.append("(" + " ".join(fields) + ")")
            counts["variable" if start[1] else "top-level"] += 1
            for captures, sample in closed_samples(raw[start.end()-1:end.end()]):
                if sample.split(" ", 3)[2].split(":")[0] == "2":
                    counts["command"] += 1
                if " | " in sample:
                    counts["computed"] += 1
                parent = "1 1 192 135"
                if captures:
                    call = [33 + captures] if captures < 5 else [38, captures + 1]
                    parent = " ".join(map(str, [3, 2 + captures, 192, 193, *([194] * captures), *call, 135]))
                case = KIT["initializer_source"]([parent, sample], path.name)
                packets.append("(" + case + ")")
                counts["prototype" if captures else "closed"] += 1
    assert counts["variable"] and counts["top-level"] and counts["closed"]
    preamble = (ROOT / "tests/emacs-frontend.cl").read_text()
    preamble = preamble[:preamble.index('(when (equal (third sb-ext:*posix-argv*) "--elisp")')]
    # Only decimal fields and parentheses enter the host script. Never read
    # or evaluate any Lisp objects from the original constants vector.
    if source is not None:
        check_c(preamble, packets, source)
    else:
        script = preamble + '''
(load "tests/emacs-elisp-ir.cl")
(with-input-from-string (in "''' + "\n".join(packets) + '''")
  (loop for s = (read-line in nil) while s do
    (let ((expr (lower-init-packet s)))
      (assert (not (begins expr "host-")))
      (check-native-ir
        (format nil ";;; -*- lexical-binding: t; -*-~%(defun init (lp-pool) ~A)~%" expr)))))
'''
        subprocess.run(["sbcl", "--noinform", "--no-sysinit", "--no-userinit", "--script", "/dev/stdin"],
                       input=script, text=True, cwd=ROOT, check=True)
    print(f"Strict lowering matched for {counts['top-level']} top-level and {counts['variable']} variable packets,"
          f" plus {counts['closed']} closure candidates and {counts['prototype']} prototypes"
          f" including {counts['command']} fixed and {counts['computed']} computed interactive candidates")


if __name__ == "__main__":
    replay(Path(sys.argv[1]), Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else None)
