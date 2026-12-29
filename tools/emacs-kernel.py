"""Compare the private ARM64 bootstrap's embedded sources without staging files."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent
SECTIONS = {
    "METAL BACKEND": "metal",
    "INTERVAL PASS": "interval",
    "ARM64 OPTIMIZER": "arm64-opt",
    "ARM64 BACKEND": "arm64",
    "PACKED FRONTEND": "packed",
    "REPL": "repl",
    "VALIDATION": "validation",
}


def embedded(source, name):
    begin = b"; BEGIN " + name.encode()
    end = b"; END " + name.encode() + b"\n"
    if name == "TRANSLATION KERNEL":
        begin += b" (generated from proof/translation.lisp)"
    begin += b"\n"
    first = source.find(begin)
    last = source.find(end)
    if (first < 0 or last < first + len(begin) or source.count(begin) != 1 or source.count(end) != 1
            or (first and source[first-1] != 10) or source[last-1] != 10):
        raise ValueError(f"Invalid embedded Lispect section: {name}")
    start = first if name == "VALIDATION" else first + len(begin)
    stop = last + len(end) if name in ("VALIDATION", "TRANSLATION KERNEL") else last
    return source[start:stop]


def check_kernel(source, root=ROOT):
    # Match check-kernel's marker rules and the Makefile's dialect order.
    make = (root / "Makefile").read_text()

    def dialect_files(key):
        match = re.search(rf"^DIALECT_{key} = (.+)$", make, re.M)
        if not match:
            raise ValueError(f"Missing DIALECT_{key} in Makefile")
        return b"".join((root / path).read_bytes() for path in match[1].split())

    expected = {name: (root / "compiler" / (file + ".lisp")).read_bytes()
                for name, file in SECTIONS.items()}
    kernel = (root / "proof/translation.lisp").read_bytes()
    head, marker, _ = kernel.partition(b"; END TRANSLATION KERNEL\n")
    if not marker:
        raise ValueError("Missing translation kernel terminator")
    expected["TRANSLATION KERNEL"] = head + marker
    runtime = dialect_files("RUNTIME").replace(b"\\", b"\\\\").replace(b'"', b'\\"')
    expected["DIALECTS"] = dialect_files("COMPILER") + b'(defun dialect-runtime () str "\n' + runtime + b'")\n'
    differences = [name for name, data in expected.items() if embedded(source, name) != data]
    if differences:
        raise ValueError("Lispect compiler differs from standalone sources: " + ", ".join(differences))
    return len(expected)


if __name__ == "__main__":
    try:
        count = check_kernel(Path(sys.argv[1]).read_bytes())
    except (OSError, ValueError) as error:
        raise SystemExit(str(error))
    print(f"Checked {count} embedded Lispect sections in memory")
