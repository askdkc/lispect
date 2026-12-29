"""Recheck the last build's remaining bytecode sites without rebuilding Emacs."""
import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
KIT = runpy.run_path(str(ROOT / 'tools/emacs-kit.py'))


def remaining(build, jobs):
    wanted = []
    for line in (build / 'definitions.tsv').read_text().splitlines():
        kind, name, symbol = line.split('\t')
        if kind not in ('bytecode', 'macro'):
            continue
        if Path(name).is_absolute() or '..' in Path(name).parts or not name.endswith('.el'):
            raise ValueError(f"Invalid library path {name}")
        wanted.append((name, symbol))
    output = build / 'remaining.tsv'
    if not wanted:
        KIT['PLAN']['save'](output, "")
        print("0 files, 0 bytecode function and macro sites")
        print(output)
        return
    previous = KIT['capture_sites'](build)
    known = {(name, row[3]) for name, rows in previous.items() for row in rows}
    files = sorted({name for name, symbol in wanted if (name, symbol) not in known})
    providers = KIT['inline_providers'](previous)
    lookup = KIT['inline_lookup'](build)
    preloaded = set((build / 'preloaded.txt').read_text().splitlines())
    env = KIT['build_environment'](build)
    with tempfile.TemporaryDirectory(dir=build) as tmp:
        work = Path(tmp)
        sites = work / 'sites'
        sites.mkdir()
        (work / 'home').mkdir()
        env.update(HOME=str(work / 'home'), EMACSLOADPATH=str(build / 'lisp'),
                   LISPECT_TREE=str(work / "lisp"))

        def capture(i):
            # Recreate only the affected files. Never replace the bytes,
            # offsets or capture records used by the installed bundle.
            paths = []
            for name in files[i:i+6]:
                path = work / "lisp" / name
                path.parent.mkdir(exist_ok=True, parents=True)
                shutil.copy2(build / 'lisp' / name, path)
                paths.append(path)
            result = subprocess.run([
                build / 'core/bootstrap-emacs', '-Q', '--batch', '--eval',
                '(setq native-comp-jit-compilation nil max-lisp-eval-depth 4200 org--inhibit-version-check t)',
                '-l', KIT['hook_source'](build, 'library-capture.el'), '-l', ROOT / 'tools/emacs-remaining.el',
                '-f', 'batch-byte-compile', *paths], cwd=work, capture_output=True,
                env=dict(env, LISPECT_SITES=str(sites / f'{i}.tsv')))
            if result.returncode:
                raise RuntimeError(result.stderr.decode(errors='replace')[-1800:])

        with ThreadPoolExecutor(max_workers=jobs) as pool:
            list(pool.map(capture, range(0, len(files), 6)))
        reasons = {}
        for path in sites.glob('*.reasons'):
            for line in path.read_text().splitlines():
                name, symbol, reason = line.split('\t', 2)
                reasons[name, symbol] = reason
        current = KIT['capture_sites'](work, providers=previous, provider_tree=build / 'lisp')
        by_name = defaultdict(list)
        for name, records in current.items():
            for record in records:
                by_name[name, record[3]].append(record)
        checks = defaultdict(list)
        status = {}
        for key in wanted:
            name, symbol = key
            if key in known:
                status[key] = ('unselected', 'previously captured')
            elif not by_name[key]:
                status[key] = ('pending', reasons.get(key, 'not captured'))
            elif len(by_name[key]) != 1:
                status[key] = ('pending', 'ambiguous definition')
            else:
                checks[name].append(by_name[key][0])

        def inspect(item):
            name, records = item
            raw = (work / 'lisp' / (name + 'c')).read_bytes()
            src = work / 'lisp' / (name + '.check')
            forms = [KIT['verified_site'](raw, name, row) for row in records]
            src.write_text(";;; -*- lexical-binding: t; -*-\n" + '\n'.join(forms) + '\n')
            if name in preloaded:
                mode, helper = 'check-preload', build / 'inline.el'
            else:
                mode, helper = 'check-library', src.with_suffix('.inline')
                helpers = KIT['library_inlines'](lookup, providers, name, forms, raw, KIT['inline_imports'](build, name))
                helper.write_text('\n'.join(helpers) + '\n')
            proc = subprocess.run([KIT['BIN'] / 'lispect-emacs', mode, src,
                                   '--inline=' + str(helper)], capture_output=True, text=True)
            if proc.returncode or proc.stdout.strip() != f'checked\t{len(forms)}':
                detail = ' '.join((proc.stdout + proc.stderr).split())
                return {(name, row[3]): ('pending', detail or 'compiler failure') for row in records}
            return {(name, row[3]): ('candidate', mode) for row in records}

        with ThreadPoolExecutor(max_workers=jobs) as pool:
            for results in pool.map(inspect, checks.items()):
                status.update(results)
        KIT['PLAN']['save'](output, ''.join(
            '\t'.join((*key, *status[key])) + '\n' for key in wanted))
        print(f"{len(files)} files, {len(wanted)} bytecode function and macro sites: "
              f"{dict(Counter(status[key][0] for key in wanted))}")
        print(output)


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('work', type=Path)
    cli.add_argument('jobs', type=int, nargs='?', default=6)
    args = cli.parse_args()
    if not 1 <= args.jobs <= 64:
        cli.error("jobs must be 1..64")
    remaining(args.work.resolve() / 'build', args.jobs)
