"""Verify the slot boundary for both audited Emacs primitive tables."""
from pathlib import Path
import subprocess
import sys
import tempfile

tool = Path(sys.argv[1]).resolve()
base = "f002cc8024e9e7680ce143369fd93399546b5774f23e1c519f0e74136582f9ea"
dbus = "583881cd00283be718ef23d90b749ead5f527021c80e387637a346bbcccdaa45"
flags = ("--with-ns --with-native-compilation=yes --with-tree-sitter --with-gnutls  "
         "CFLAGS=-O2 CPPFLAGS=-I/opt/homebrew/include LDFLAGS=-L/opt/homebrew/lib")


def probe(digest, options=flags, cut=0):
    profile = (f'("31.1.90" "aarch64-apple-darwin27.3.0" 2305843009213693951 '
               f't "9463d261" "{digest}" "{options}" {cut})')
    target.write_text(f"#!/bin/sh\ncat <<'PROFILE'\n{profile}\nPROFILE\n")
    target.chmod(0o755)


with tempfile.TemporaryDirectory() as tmp:
    target = Path(tmp) / "emacs"
    arg = f"--emacs={target}"
    for shift in (0, 6):
        # The Emacs probe removes the six checked D-Bus entries before hashing.
        probe(base, cut=53 if shift else 0)
        assert subprocess.check_output([tool, "abi", arg], text=True).strip() == "9463d261"
        code = subprocess.check_output([tool, "emit-eln", "tests/emacs-native.el", arg], text=True)
        assert "9463d261" in code and "freloc_link_table[LP_SLOT(i)]" in code
        # Runtime helpers occupy 0..14. D-Bus inserts six entries after
        # the first 38 primitives and before kqueue-valid-p.
        for i in range(15 + 1486):
            expected = i if i < 15 + 38 else i + shift
            code += f'\n_Static_assert(LP_SLOT({i}) == {expected}, "slot {i}");'
        subprocess.run(["clang", "-x", "c", "-fsyntax-only", "-"], input=code,
                       text=True, check=True)
    for digest, options in [("0" * 64, flags), (dbus, flags), (base, flags + " --with-x")]:
        probe(digest, options)
        result = subprocess.run([tool, "abi", arg], capture_output=True)
        assert result.returncode != 0 and b"E_ABI" in result.stderr
