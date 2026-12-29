"""Run upstream ERT groups against a built or relocated Lispect Emacs."""
import argparse
import os
from pathlib import Path
import re
import shutil
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
GROUPS = [
    "subr", "simple", "replace", "json", "calendar/calendar",
    *("emacs-lisp/" + name for name in (
        "bytecomp", "cconv", "range", "seq", "map", "subr-x", "rx", "cl-lib", "cl-seq", "cl-macs",
        "backquote", "byte-run", "cl-extra", "cl-generic", "cl-preloaded", "gv",
        "lisp-mode", "macroexp", "nadvice", "pcase", "ring", "thunk")),
]
SUMMARY = re.compile(r'^Ran (\d+) tests?, (\d+) results? as expected, (\d+) unexpected'
                     r'(?:, (\d+) skipped)?', re.M)


def exercise(source, exe, logs, home):
    tests = source / 'test'
    lisp = tests / 'lisp'
    env = {k: v for k, v in os.environ.items() if not k.startswith('EMACS')}
    env.update(EMACS_SOURCE=str(source), HOME=str(home), LC_ALL='C')
    # These tests intentionally compile fixtures next to the test file.
    # Keep the checkout read-only and collect trampoline files in HOME.
    for name in ('macroexp-tests.el', 'macroexp-resources', 'bytecomp-tests.el', 'bytecomp-resources'):
        item = lisp / 'emacs-lisp' / name
        (shutil.copytree if item.is_dir() else shutil.copy2)(item, home / name)
    total = expected = skipped = 0
    failed = []
    for group in ['core', 'data', *GROUPS]:
        cmd = [exe, '-Q', '--batch', '--eval', '(setq native-comp-jit-compilation nil)']
        if group == 'core':
            cmd += ['-l', ROOT / 'bench/emacs/core/ert.el']
        else:
            path = lisp / (group + '-tests.el')
            if group == 'data':
                path = tests / 'src/data-tests.el'
            elif group in ('emacs-lisp/macroexp', 'emacs-lisp/bytecomp'):
                path = home / path.name
            cmd += ['-L', lisp, '-L', tests, '-l', 'ert', '-l', path,
                    '-f', 'ert-run-tests-batch-and-exit']
        log = logs / (group.replace('/', '-') + '.log')
        with log.open('wb') as out, tempfile.TemporaryDirectory() as tmp:
            # Emacs 31 simple-tests.el interpolates invocation-directory
            # into shell-command without quoting it. Use the same bundle
            # via a shell-safe path for this one group only.
            if group == 'simple' and shlex.quote(str(exe)) != str(exe):
                bundle = next((p for p in exe.parents if p.suffix == '.app'), None)
                if bundle:
                    alias = Path(tmp) / 'Test.app'
                    alias.symlink_to(bundle, target_is_directory=True)
                    cmd[0] = alias / exe.relative_to(bundle)
                    if not cmd[0].samefile(exe) or shlex.quote(str(cmd[0])) != str(cmd[0]):
                        raise ValueError('Cannot form a shell-safe test executable path')
                    out.write(b'Using a temporary bundle symlink for unquoted shell commands.\n')
                    out.flush()
            result = subprocess.run(cmd, env=env, cwd=home, stdout=out, stderr=subprocess.STDOUT)
        rows = SUMMARY.findall(log.read_text(errors='replace'))
        if result.returncode or len(rows) != 1:
            failed.append(str(log))
            continue
        count, good, unexpected, omissions = (int(n or 0) for n in rows[0])
        if not count or unexpected or count != good + omissions:
            failed.append(str(log))
        total += count
        expected += good
        skipped += omissions
    if failed:
        raise SystemExit("Failed ERT groups, see logs\n" + "\n".join(failed))
    print(f"{len(GROUPS)+2} groups, {total} tests, {expected} expected results, {skipped} skipped")


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('source', type=Path)
    cli.add_argument('executable', type=Path)
    cli.add_argument('logs', type=Path)
    a = cli.parse_args()
    a.logs.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(dir=a.logs.resolve()) as directory:
        exercise(a.source.resolve(), a.executable.resolve(), a.logs.resolve(), Path(directory))
