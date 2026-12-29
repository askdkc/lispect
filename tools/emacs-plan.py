"""Validate all captured units before compiling any, with per-unit diagnostics."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
import json
from pathlib import Path
import re
import runpy
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / 'target/arm64/lispect-emacs'


def save(path, text):
    with tempfile.NamedTemporaryFile('w', dir=path.parent, delete=False) as out:
        out.write(text)
    Path(out.name).replace(path)


def preload_units(build):
    """Read the exact definitions present at the end of loadup."""
    rows = {}
    for i, row in enumerate((build / 'selected.sexp').read_text().splitlines()):
        match = re.match(r'^\(((?:\\.|[^\\\s])+) "([^"]+)" ', row)
        if not match:
            raise ValueError(f"Invalid preload selection at line {i+1}")
        name, owner = match.groups()
        src = build / f'lispect-preload-{i//100:03d}.el'
        rows.setdefault(src, []).append((owner, name, row.endswith(' macro))')))
    if not rows:
        raise ValueError("No preloads in selection")
    return rows


def runtime_names(build):
    source = (build / "library-loader.el").read_text()
    names = re.findall(r'^\(defun ([^\s()]+) ', source, re.M)
    if (not names or len(names) != len(set(names))
            or any(not name.startswith("lispect--") for name in names)):
        raise ValueError("Missing, duplicate or unexpected Lispect runtime functions")
    return names


def units(build):
    """Read slot order from the capture manifests, not a directory glob."""
    rows = preload_units(build)
    hook = build / "site-load.el"
    if hook.exists() and "lispect-runtime.eln" in hook.read_text():
        rows[build / "lispect-runtime.el"] = [
            ("library-loader.el", name, False) for name in runtime_names(build)]
    for line in (build / 'libraries.tsv').read_text().splitlines():
        owner, name, unit, slot, _, _, sig = line.split('\t')
        src = build / 'libraries' / f'lib-{int(unit)}.el'
        entries = rows.setdefault(src, [])
        if len(entries) != int(slot) or int(slot) >= 100:
            raise ValueError(f"Invalid slot in {line}")
        entries.append((owner, name, sig.endswith(' macro)')))
    if not any(src.parent != build for src in rows):
        raise ValueError("No captured libraries")
    return rows


def check(build, jobs, tool=TOOL):
    if not 1 <= jobs <= 64:
        raise ValueError("jobs must be 1..64")
    rows = units(build)
    directory = build / 'preflight'
    directory.mkdir(exist_ok=True)
    cache = directory / 'checked.json'
    old = json.loads(cache.read_text()) if cache.is_file() else {}
    version = sha256(tool.read_bytes() + Path(__file__).read_bytes()).hexdigest()
    # Remember required helpers so removing an input cannot silently
    # turn a compile-time expansion into a runtime lookup on a retry.
    required = directory / 'helpers.json'
    if not required.exists():
        helpers = [str(p.relative_to(build)) for p in rows
                   if p.parent != build and p.with_suffix('.inline.el').is_file()]
        save(required, json.dumps(helpers))
    required_helpers = set(json.loads(required.read_text()))

    def inspect(src):
        label = str(src.relative_to(build))
        preload = src.parent == build
        mode = 'check-preload' if preload else 'check-library'
        private = build / 'inline.el' if preload else src.with_suffix('.inline.el')
        cmd = [tool, mode, src]
        try:
            content = src.read_bytes()
            digest = sha256(json.dumps([version, mode, rows[src]]).encode())
            digest.update(sha256(content).digest())
            if preload or label in required_helpers or private.exists():
                digest.update(sha256(private.read_bytes()).digest())
                cmd.append('--inline=' + str(private))
            key = digest.hexdigest()
            if old.get(label) == key:
                return label, key, [], True
            expected = [('defmacro' if macro else 'defun', name) for _, name, macro in rows[src]]
            actual = re.findall(r'^\((defun|defmacro) ((?:\\.|[^\\\s])+) ', content.decode(), re.M)
            if actual != expected:
                return label, None, [(label, '-', '-', 'definition order or kind differs from manifest')], False
            proc = subprocess.run(cmd, capture_output=True, text=True)
            if proc.returncode == 0 and proc.stdout.strip() == f'checked\t{len(expected)}':
                return label, key, [], False
            failures = []
            for line in proc.stdout.splitlines():
                if line.startswith('reject\t'):
                    _, pos, name, reason = line.split('\t', 3)
                    owner = rows[src][int(pos)-1][0] if 0 < int(pos) <= len(expected) else "-"
                    failures.append((label, owner, name, reason))
            if not failures:
                failures.append((label, '-', '-', proc.stderr.strip() or "invalid checker result"))
            return label, None, failures, False
        except (OSError, UnicodeError) as exc:
            return label, None, [(label, '-', '-', str(exc))], False

    with ThreadPoolExecutor(max_workers=jobs) as pool:
        results = list(pool.map(inspect, rows))
    passed = {label: key for label, key, _, _ in results if key is not None}
    failures = [row for _, _, errors, _ in results for row in errors]
    reused = sum(cached for _, _, _, cached in results)
    report = directory / 'errors.tsv'
    save(report, ''.join('\t'.join(field.replace('\t', ' ').replace('\n', ' ') for field in row)
                         + '\n' for row in failures))
    save(cache, json.dumps(passed, sort_keys=True))
    print(f"Checked {len(rows)-reused} units, reused {reused}, {len(failures)} errors", flush=True)
    if failures:
        raise ValueError(f"ELN preflight failed (unit, source, symbol, reason): {report}")
    return passed


def compile_units(build, stage, jobs, env, tool=TOOL):
    """Compile only changed units. Nothing in stage is on the app's load path."""
    # Deep signing rewrites ELNs. Never compare a published app against
    # unsigned link hashes or overwrite a signed unit during a retry.
    for folder in ("preloaded", "lispect"):
        if not (stage / folder).resolve().is_relative_to(build.resolve()):
            raise ValueError("ELN staging must stay inside the build directory")
    checks = check(build, jobs, tool)
    directory = build / "preflight"
    report = directory / "errors.tsv"
    cache = directory / "compiled.json"
    boot = (build / "core/bootstrap-emacs").resolve()
    profile = runpy.run_path(str(ROOT / 'tools/emacs-tree.py'))['identity'](tool, str(boot))
    target = sha256(json.dumps(profile, sort_keys=True).encode()).hexdigest()
    old = json.loads(cache.read_text()) if cache.is_file() else {}
    rows = units(build)
    for folder in ("preloaded", "lispect"):
        (stage / folder).mkdir(parents=True, exist_ok=True)

    def compile_one(src):
        label = str(src.relative_to(build))
        preload = src.parent == build
        key = [checks[label], target]
        result = stage / ('preloaded' if preload else 'lispect') / src.with_suffix('.eln').name
        if (result.is_file() and not result.is_symlink() and label in old and
                old[label] == [key, sha256(result.read_bytes()).hexdigest()]):
            return label, old[label], None, True
        with tempfile.TemporaryDirectory(dir=directory) as tmp:
            out = Path(tmp) / result.name
            if preload:
                command = [tool, 'eln-preload', src, out, '--emacs=' + str(boot),
                           '--inline=' + str(build / 'inline.el')]
            else:
                helper = src.with_suffix('.inline.el')
                deps = '--inline=' + str(helper) if helper.is_file() else src.parent
                command = [tool, 'eln-library-batch', boot, src, out, deps]
            proc = subprocess.run(command, env=dict(env, EMACSLOADPATH=str(build / 'lisp')),
                                  capture_output=True, text=True)
            if proc.returncode or not out.is_file() or not out.stat().st_size:
                return label, None, proc.stderr.strip() or 'missing ELN', False
            digest = sha256(out.read_bytes()).hexdigest()
            out.replace(result)
            return label, [key, digest], None, False

    def attempt(src):
        try:
            return compile_one(src)
        except (OSError, UnicodeError) as exc:
            return str(src.relative_to(build)), None, str(exc), False

    with ThreadPoolExecutor(max_workers=jobs) as pool:
        results = list(pool.map(attempt, sorted(rows, key=lambda p: -p.stat().st_size)))
    passed = {label: key for label, key, _, _ in results if key}
    errors = [(label, err) for label, _, err, _ in results if err]
    reused = sum(cached for _, _, _, cached in results)
    save(cache, json.dumps(passed, sort_keys=True))
    save(report, ''.join(f"{label}\t-\t-\t" + reason.replace("\n", " ").replace("\t", " ") + "\n"
                         for label, reason in errors))
    print(f"Compiled {len(passed)-reused} units, reused {reused}, {len(errors)} errors", flush=True)
    if errors:
        raise ValueError(f"Native compilation failed: {report}")
    expected = {p.with_suffix('.eln').name for p in rows}
    actual = {p.name for p in stage.glob('*/*.eln')}
    if actual != expected:
        raise ValueError("Unexpected staged ELN set")
    # Refuse to publish a mix of old and new inputs after a concurrent edit.
    if check(build, jobs, tool) != checks:
        raise ValueError("Captured sources changed during compilation")


if __name__ == '__main__':
    import argparse
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("work", type=Path)
    cli.add_argument("jobs", type=int, nargs="?", default=6)
    a = cli.parse_args()
    try:
        check(a.work.resolve() / 'build', a.jobs)
    except (OSError, ValueError) as exc:
        cli.error(str(exc))
