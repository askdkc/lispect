"""Cross-check the block import, independent compiler output and final link."""
from pathlib import Path
import json
import re
import sys
import subprocess

work = Path(sys.argv[1]).resolve()
directory = work / "units"
objects = (directory / "objects.txt").read_text().splitlines()
link = (directory / "temacs.map").read_text()
files = {int(i): n for i, n in re.findall(r'^\[ *(\d+)\] (\S+\.o)$', link, re.M)}
inputs = {name for name in files.values() if '/' not in name and not name.startswith("lispect-")}
if not objects or set(objects) != inputs or len(set(objects)) != len(objects):
    raise SystemExit(f"object list and link map disagree: {set(objects) ^ inputs}")
symbols = {(files.get(int(i)), name) for i, name in
           re.findall(r'^0x[0-9A-Fa-f]+\s+0x[0-9A-Fa-f]+\s+\[ *(\d+)\] (.+)$', link, re.M)}
compiler = work / "generated/lispect-unit"
decoder = json.JSONDecoder()
expected = []
for obj in objects:
    stem = obj[:-2]
    source = directory / (stem + ".lisp")
    rows = (directory / (stem + ".tsv")).read_text().splitlines()
    names = [decoder.raw_decode(line[len('(native ('):])[0]
             for line in source.read_text().splitlines() if line.startswith('(native (')]
    if [r.split('\t')[1] for r in rows] != names:
        raise SystemExit(f"missing function in {stem}")
    rebuilt = subprocess.check_output([compiler, source])
    if rebuilt != (directory / (stem + ".native.ll")).read_bytes():
        raise SystemExit(f"native output differs for {stem}")
    expected.extend(rows)
if (directory / "manifest.tsv").read_text().splitlines() != expected:
    raise SystemExit("incomplete native module manifest")
matched = 0
with (directory / "linked.tsv").open("w") as out:
    for line in expected:
        stem, fn, route, effects = line.split('\t')
        if route != "lispect":
            raise SystemExit(f"untranslated function {fn}")
        raw = fn[1:].strip('"')
        name = raw[3:] if raw.startswith(r'\01') else '_' + raw
        visible = (stem + '.o', name) in symbols
        matched += int(visible)
        out.write(line + '\t' + ('matched' if visible else 'no-exact-symbol') + '\n')
print(f"{len(objects)} module objects in link map, {len(expected)} translated functions, "
      f"{matched} exact object/symbol matches")
