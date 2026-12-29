"""Build ELN units from a trusted, stationary Emacs checkout. Never load them."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile


def digest(path, binary=None):
    h = sha256()
    with path.open("rb") as f:
        unicode_table = False
        first = True
        for block in iter(lambda: f.read(256 * 1024), b""):
            h.update(block)
            if binary is not None:
                if first:
                    first = False
                    if block.startswith(b";ELC"):
                        binary[path] = "BYTECODE"
                    elif path.name.startswith("uni-") and b"unidata-gen-file" in block[4:260]:
                        unicode_table = True
                if unicode_table and b"\0" in block:
                    binary[path] = "UNIDATA"
                    unicode_table = False
    return h.hexdigest()


def identity(tool, target, profile=None):
    def query(*args):
        return subprocess.check_output(args, text=True).strip()

    # A project build already has the validated, complete ABI profile.
    abi = profile if profile is not None else query(tool, "abi-profile", target)
    return [digest(tool), abi,
            query("clang", "--version"), query("xcrun", "--show-sdk-path"),
            sha256(query("clang", "-mcpu=native", "-dM", "-E", "-x", "c", "/dev/null").encode()).hexdigest(),
            {k: os.getenv(k) for k in ("SDKROOT", "DEVELOPER_DIR", "MACOSX_DEPLOYMENT_TARGET",
                                      "CPATH", "C_INCLUDE_PATH", "LIBRARY_PATH")}]


def inputs(index=None, binary=None):
    for directory, _, files in os.walk(".", onerror=raise_error):
        # require imports templates only from sibling .el files. Include
        # symlinked dependencies in the key even though find skips them.
        names = sorted(n for n in files if n.lower().endswith(".el"))
        if not names:
            continue
        siblings = [p for n in names if (p := Path(directory, n)).is_file()]
        # Match the compiler's restricted require names and the actual
        # filesystem's case behavior. Include symlinked regular files.
        features = sorted({p.stem.lower() for p in siblings if re.fullmatch(r"[a-zA-Z0-9_-]+", p.stem)
                           and (p.name == p.name.lower() or p.with_name(p.name.lower()).is_file())})
        if index is not None:
            index[Path(directory)] = "(" + " ".join(features) + ")"
        key = sha256(json.dumps([features, [(p.name, digest(p, binary)) for p in siblings]]).encode()).hexdigest()
        for path in siblings:
            if path.name.endswith(".el") and not path.is_symlink():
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


def regular(path):
    try:
        return stat.S_ISREG(path.lstat().st_mode)
    except (FileNotFoundError, NotADirectoryError):
        return False


def artifact(out, source, checked):
    dest = out / source.with_suffix(".eln")
    # Even an in-tree symlink could redirect removal to another unit.
    if dest.parent not in checked:
        if dest.parent.resolve() != dest.parent:
            raise ValueError(f"redirected output directory: {dest}")
        checked.add(dest.parent)
    return dest


def obsolete(out, previous, records, logs):
    stale = previous.keys() - records.keys()
    manifest = out / "manifest.tsv"
    if not stale or not regular(manifest):
        return
    try:
        rows = set(manifest.read_text().splitlines())
    except UnicodeError:
        return
    checked = set()
    for name in stale:
        source = Path(name)
        entry = previous[name]
        if (source.is_absolute() or ".." in source.parts or str(source) != name
                or not name.endswith(".el") or any(c in name for c in "\0\r\n\t")
                or not isinstance(entry, list) or len(entry) != 3
                or not valid_row(source, entry[2]) or entry[2] not in rows):
            continue
        try:
            dest = artifact(out, source, checked)
        except (ValueError, RuntimeError, OSError):
            continue
        if regular(dest) and digest(dest) == entry[1]:
            yield dest
            log = dest.with_suffix(".eln.log")
            if name in logs and regular(log) and digest(log) == logs[name]:
                yield log


def publish(out, changes):
    # Single writer. Keep the previous generation until both indexes are in place.
    backup = Path(tempfile.mkdtemp(dir=out, prefix=".eln-backup-"))
    undo = []
    try:
        for dest, incoming in changes:
            if incoming is not None:
                dest.parent.mkdir(parents=True, exist_ok=True)
            saved = None
            if dest.is_symlink() or dest.exists():
                if not regular(dest):
                    raise ValueError(f"unsafe output: {dest}")
                saved = backup / dest.relative_to(out)
                saved.parent.mkdir(parents=True, exist_ok=True)
                dest.replace(saved)
            undo.append((dest, saved))
            if incoming is not None:
                incoming.replace(dest)
    except BaseException:
        # Leave the backup for manual recovery if the filesystem also fails
        # during rollback.
        for dest, saved in reversed(undo):
            if saved is None:
                dest.unlink(missing_ok=True)
            else:
                saved.replace(dest)
        shutil.rmtree(backup)
        raise
    shutil.rmtree(backup)


def batch_input(profile, index, batch):
    # One list per distinct directory, in first-use order. No filesystem
    # paths enter the Lispect reader. Directory names stay in argv.
    dirs = dict.fromkeys(path.parent for path in batch)
    return ("\n".join([profile, *(index[d] for d in dirs)]) + "\n").encode()


def build(tool, profile, index, out, batch):
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        args = [tool, "eln-batch", "--indexed-stdin"]
        for i, path in enumerate(batch):
            args.extend(["./" + str(path), Path(tmp, f"{i}.eln"), path.parent])
        result = subprocess.run(args, input=batch_input(profile, index, batch), capture_output=True)
        rows = result.stdout.decode().splitlines()
        if result.returncode or len(rows) != len(batch):
            sys.stderr.buffer.write(result.stderr)
            raise RuntimeError(f"ELN batch failed for {batch}")
        records = {}
        log_hash = sha256(result.stderr).hexdigest()
        for i, (path, row) in enumerate(zip(batch, rows)):
            if not valid_row(path, row):
                raise ValueError(row)
            dest = out / path.with_suffix(".eln")
            dest.parent.mkdir(parents=True, exist_ok=True)
            obj = Path(tmp, f"{i}.eln")
            records[str(path)] = (digest(obj), row, log_hash)
            obj.replace(dest)
            dest.with_suffix(".eln.log").write_bytes(result.stderr)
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
    previous, logs, old = {}, {}, {}
    if regular(cache):
        try:
            saved = json.loads(cache.read_text())
            if isinstance(saved["units"], dict) and isinstance(saved["profile"], list):
                previous = saved["units"]
                if isinstance(saved.get("logs"), dict):
                    logs = saved["logs"]
                if incremental == "1" and saved["profile"] == profile:
                    old = previous
        except (KeyError, TypeError, ValueError):
            pass
    index, binary = {}, {}
    files = dict(inputs(index, binary))
    records, pending, rows = {}, [], []
    checked = set()
    for path, key in files.items():
        if path in binary:
            rows.append(binary[path] + "\t./" + str(path))
            continue
        dest = artifact(out, path, checked)
        entry = old.get(str(path))
        if (isinstance(entry, list) and len(entry) == 3 and entry[0] == key and valid_row(path, entry[2])
                and regular(dest) and digest(dest) == entry[1]):
            records[str(path)] = entry
        else:
            pending.append(path)
    # Spread small trees across workers. Share the validated ABI across batches.
    width = min(16, max(1, (len(pending) + jobs - 1) // jobs))
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        stage = Path(tmp)
        new_logs = {name: logs[name] for name in records if name in logs}
        replacements = []
        with ThreadPoolExecutor(max_workers=jobs) as pool:
            batches = (pending[i:i+width] for i in range(0, len(pending), width))
            for batch in pool.map(lambda b: build(tool, profile[1], index, stage, b), batches):
                for name, (checksum, row, log_hash) in batch.items():
                    records[name] = [files[Path(name)], checksum, row]
                    new_logs[name] = log_hash
                    dest = out / Path(name).with_suffix(".eln")
                    replacements.extend((dest, dest.with_suffix(".eln.log")))
        removals = list(obsolete(out, previous, records, logs))
        if (pending or removals) and (dict(inputs()) != files or identity(tool, target) != profile):
            raise RuntimeError("ELN inputs changed during build")
        rows.extend(entry[2] for entry in records.values())
        (stage / "manifest.tsv").write_text("".join(row + "\n" for row in sorted(rows)))
        (stage / cache.name).write_text(json.dumps(dict(profile=profile, units=records, logs=new_logs)))
        replacements.extend((out / "manifest.tsv", cache))
        changes = [(dest, None) for dest in removals]
        changes.extend((dest, stage / dest.relative_to(out)) for dest in replacements)
        publish(out, changes)
    counts = [entry[2].split("\t") for entry in records.values()]
    print(f"{len(records)} modules, {len(pending)} built, {len(records)-len(pending)} reused, "
          f"{len(files)-len(records)} binary files skipped, "
          f"{sum(int(r[3]) for r in counts)}/{sum(int(r[2]) for r in counts)} direct defun candidates")


if __name__ == "__main__":
    main(*sys.argv[1:])
