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
expected.update(("_free_cons", "_lp_cons_sweep", "_list1", "_list2", "_list3", "_list4", "_list5", "_listn",
                 "_make_clear_bool_vector", "_make_uninit_bool_vector", "_bool_vector_fill",
                 "_allocate_vector_block", "_setup_on_free_list", "_allocate_vector", "_allocate_nil_vector", "_allocate_pseudovector", "_make_vector", "_build_marker", "_set_marker_restricted", "_set_marker_both", "_set_marker_restricted_both",
                 "_detach_marker", "_unchain_marker", "_marker_position", "_marker_byte_position",
                 "_map_char_table_for_charset", "_map_char_table", "_uniprop_table", "_get_unicode_property", "_char_table_set", "_char_table_set_range",
                 "_copy_char_table", "_char_table_ref", "_char_table_ref_and_range",
                 "_lp_init_casetab", "_list_length", "_string_cmp", "_validate_subarray", "_substring_both", "_string_char_to_byte", "_string_byte_to_char"))
obj = src / "lispect-primitives.o"
if obj.read_bytes() != (gen / "primitives.o").read_bytes():
    raise SystemExit("Wrong primitive object in Emacs build")
if symbols(obj, "-gU") != expected:
    raise SystemExit("Object exports differ from generated Lispect")
hosts = "alloc insdel data casefiddle casetab chartab category charset keymap fns search buffer marker editfns window frame character process lread treesit".split()
# HarfBuzz is optional. Its native reader has no other C callers.
if (src / "hbfont.o").is_file():
    hosts.append("hbfont")
imports = set()
for host in hosts:
    path = src / (host + ".o")
    remaining = symbols(path, "-gU") & expected
    if remaining:
        raise SystemExit(f"{host} still defines {sorted(remaining)}")
    imports.update(symbols(path, "-u"))
required = expected if "hbfont" in hosts else expected - {"_get_unicode_property"}
for source, actual in [("host references", imports), ("linked app", symbols(binary, "-gU"))]:
    if required - actual:
        raise SystemExit(f"Missing {source} for {sorted(required - actual)}")
print(f"{len(expected)} Lispect exports checked against {len(hosts)} host objects and the linked app")
