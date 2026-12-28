"""Build ELN units from a trusted, stationary Emacs checkout. Never load them."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def digest(path):
    h = sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(256 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def identity(tool, target):
    def query(*args):
        return subprocess.check_output(args, text=True).strip()

    # The compiler also probes the exact ABI in each batch before linking.
    return [digest(tool), query(tool, "abi", "--emacs=" + target),
            query("clang", "--version"), query("xcrun", "--show-sdk-path"),
            sha256(query("clang", "-mcpu=native", "-dM", "-E", "-x", "c", "/dev/null").encode()).hexdigest(),
            {k: os.getenv(k) for k in ("SDKROOT", "DEVELOPER_DIR", "MACOSX_DEPLOYMENT_TARGET",
                                      "CPATH", "C_INCLUDE_PATH", "LIBRARY_PATH")}]


def inputs():
    for directory, _, files in os.walk(".", onerror=raise_error):
        # require imports templates only from sibling .el files. Include
        # symlinked dependencies in the key even though find skips them.
        names = sorted(n for n in files if n.lower().endswith(".el"))
        if not names:
            continue
        siblings = [Path(directory, n) for n in names]
        key = sha256(json.dumps([(p.name, digest(p)) for p in siblings if p.is_file()]).encode()).hexdigest()
        for path in siblings:
            if path.name.endswith(".el") and path.is_file() and not path.is_symlink():
                if any(c in str(path) for c in "\t\r\n"):
                    raise ValueError("ELN manifest requires single-line paths without tabs")
                yield path, key


def raise_error(error):
    raise error


def valid_row(path, row):
    if not isinstance(row, str):
        return False
    fields = row.split("\t")
    return (fields[0] == "./" + str(path) and len(fields) == 7
            and all(v.isdecimal() for v in fields[1:]))


def build(tool, target, out, batch):
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        args = [tool, "eln-batch", target]
        for i, path in enumerate(batch):
            args.extend(["./" + str(path), Path(tmp, f"{i}.eln"), path.parent])
        result = subprocess.run(args, capture_output=True)
        rows = result.stdout.decode().splitlines()
        if result.returncode or len(rows) != len(batch):
            sys.stderr.buffer.write(result.stderr)
            raise RuntimeError(f"ELN batch failed for {batch}")
        records = {}
        for i, (path, row) in enumerate(zip(batch, rows)):
            if not valid_row(path, row):
                raise ValueError(row)
            dest = out / path.with_suffix(".eln")
            if out not in dest.parent.resolve().parents and dest.parent.resolve() != out:
                raise ValueError(f"output directory escapes build tree: {dest}")
            dest.parent.mkdir(parents=True, exist_ok=True)
            obj = Path(tmp, f"{i}.eln")
            records[str(path)] = [digest(obj), row]
            obj.replace(dest)
            log = Path(tmp, "warnings")
            log.write_bytes(result.stderr)
            log.replace(str(dest) + ".log")
        return records


def main(tool, target, root, out, jobs, incremental):
    tool, out = Path(tool).resolve(), Path(out).resolve()
    if os.sep in target:
        target = str(Path(target).absolute())
    jobs = int(jobs)
    if not 1 <= jobs <= 64 or incremental not in ("0", "1"):
        raise ValueError("expected EMACS_JOBS=1..64 and EMACS_INCREMENTAL=0 or 1")
    out.mkdir(parents=True, exist_ok=True)
    os.chdir(root)
    profile = identity(tool, target)
    cache = out / ".eln-build.json"
    old = {}
    if incremental == "1" and cache.is_file():
        try:
            saved = json.loads(cache.read_text())
            if saved["profile"] == profile and isinstance(saved["units"], dict):
                old = saved["units"]
        except (KeyError, TypeError, ValueError):
            pass
    files = dict(inputs())
    records, pending, rows = {}, [], []
    for path, key in files.items():
        with path.open("rb") as f:
            if f.read(4) == b";ELC":
                rows.append("BYTECODE\t./" + str(path))
                continue
        dest = out / path.with_suffix(".eln")
        entry = old.get(str(path))
        if (isinstance(entry, list) and len(entry) == 3 and entry[0] == key and valid_row(path, entry[2])
                and dest.is_file() and not dest.is_symlink() and digest(dest) == entry[1]):
            records[str(path)] = entry
        else:
            pending.append(path)
    # Spread small trees across workers. Large trees amortize Emacs startup.
    width = min(16, max(1, (len(pending) + jobs - 1) // jobs))
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        batches = (pending[i:i+width] for i in range(0, len(pending), width))
        for batch in pool.map(lambda b: build(tool, target, out, b), batches):
            for name, record in batch.items():
                records[name] = [files[Path(name)], *record]
    if pending and (dict(inputs()) != files or identity(tool, target) != profile):
        raise RuntimeError("ELN inputs changed during build")
    rows.extend(entry[2] for entry in records.values())
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        for name, data in [("manifest.tsv", "".join(row + "\n" for row in sorted(rows))),
                           (cache.name, json.dumps(dict(profile=profile, units=records)))]:
            path = Path(tmp, name)
            path.write_text(data)
            path.replace(out / name)
    counts = [entry[2].split("\t") for entry in records.values()]
    print(f"{len(records)} modules, {len(pending)} built, {len(records)-len(pending)} reused, "
          f"{len(files)-len(records)} binary files skipped, "
          f"{sum(int(r[3]) for r in counts)}/{sum(int(r[2]) for r in counts)} direct defun candidates")


if __name__ == "__main__":
    main(*sys.argv[1:])
