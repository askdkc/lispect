"""Verify that the generated primitive definitions supply the host's subrs."""
from pathlib import Path
import re
import subprocess
import sys

work = Path(sys.argv[1])
gen = work / "generated"
src = work / "src/src"
binary = work / "Lispect.app/Contents/MacOS/Emacs"


def symbols(path, flags):
    lines = subprocess.check_output(["nm", flags, path], text=True).splitlines()
    return {line.split()[-1] for line in lines if line.strip()}


exports = re.findall(r"^\(defun lp_dp_export_f(\w+) ", (gen / "primitives.lisp").read_text(), re.M)
expected = {"_F" + name for name in exports}
if not expected or len(exports) != len(expected):
    raise SystemExit("Missing or duplicate Lispect primitive definitions")
expected.add("_list_length")
obj = src / "lispect-primitives.o"
if obj.read_bytes() != (gen / "primitives.o").read_bytes():
    raise SystemExit("Wrong primitive object in Emacs build")
if symbols(obj, "-gU") != expected:
    raise SystemExit("Object exports differ from generated Lispect")
hosts = "data fns buffer window character process lread treesit".split()
imports = set()
for host in hosts:
    path = src / (host + ".o")
    remaining = symbols(path, "-gU") & expected
    if remaining:
        raise SystemExit(f"{host} still defines {sorted(remaining)}")
    imports.update(symbols(path, "-u"))
for source, actual in [("host references", imports), ("linked app", symbols(binary, "-gU"))]:
    if expected - actual:
        raise SystemExit(f"Missing {source} for {sorted(expected - actual)}")
print(f"{len(expected)} Lispect exports checked against {len(hosts)} host objects and the linked app")
