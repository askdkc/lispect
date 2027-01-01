"""Time uncompiled Lisp functions inside existing batch editors."""
import argparse
from hashlib import sha256
import itertools
import json
from pathlib import Path
import platform
import runpy
from statistics import median, quantiles
import subprocess
import tempfile

SCRIPT = Path(__file__).with_suffix('.el').resolve()
RUNTIME = runpy.run_path(str(SCRIPT.with_name('whole-runtime.py')))
TASKS = {'lp-source-dotimes': 300000, 'lp-source-while': 300000, 'lp-source-collect': 40000}


def expected(key, n):
    if key == 'lp-source-collect':
        value = '(' + ' '.join(str(i*7919 % 40009) for i in range(n)) + ')'
    else:
        value = str(sum(i*17 & 1023 for i in range(n)))
    return sha256(value.encode()).hexdigest()


def measure(exe, oracle):
    with tempfile.TemporaryDirectory(prefix='lispect-source-') as home:
        run = subprocess.run([exe, '-Q', '--batch', '-l', SCRIPT], check=True, capture_output=True,
                             text=True, env=RUNTIME['environment'](exe, home), timeout=90)
    rows = {}
    for line in run.stdout.splitlines():
        key, n, us, cells, gcs, result = line.split('\t')
        if (key in rows or TASKS[key] != int(n) or oracle[key] != result or int(us) < 10 or
                (key == 'lp-source-collect' and int(cells) < int(n))):
            raise ValueError(f'unexpected {key} measurement: {line}')
        rows[key] = dict(us=int(us), conses=int(cells), gcs=int(gcs))
    if rows.keys() != TASKS.keys() or run.stderr:
        raise ValueError(f'unexpected editor output: {run.stderr[:180]}')
    return rows


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('standard', type=Path)
    ap.add_argument('candidate', type=Path)
    ap.add_argument('--before', type=Path)
    ap.add_argument('--rounds', type=int, default=18)
    args = ap.parse_args()
    paths = {k: p.resolve(strict=True) for k, p in vars(args).items() if isinstance(p, Path)}
    order = tuple(itertools.permutations(paths))
    if args.rounds <= 0 or args.rounds % len(order):
        ap.error(f'choose a positive multiple of {len(order)} rounds')
    info = RUNTIME['editor_inputs'](paths)
    oracle = {k: expected(k, n) for k, n in TASKS.items()}
    report = dict(host=platform.mac_ver()[0], arch=platform.machine(), rounds=args.rounds,
                  script_sha256=RUNTIME['digest'](SCRIPT), editor_inputs=info, counts=TASKS,
                  executables={k: RUNTIME['digest'](p) for k, p in paths.items()}, result_sha256=oracle)
    data = {k: [] for k in paths}
    for i in range(args.rounds):
        for key in order[i % len(order)]:
            data[key].append(measure(paths[key], oracle))
    report['samples'] = data
    report['summary'] = {}
    for key in TASKS:
        times = {label: [v[key]['us'] for v in samples] for label, samples in data.items()}
        ratios = [a/b for a, b in zip(times['standard'], times['candidate'])]
        report['summary'][key] = dict(median_us={k: median(v) for k, v in times.items()},
                                      wins=sum(speed > 1 for speed in ratios),
                                      paired_speed=median(ratios),
                                      q1=quantiles(ratios, method='inclusive')[0])
    if RUNTIME['editor_inputs'](paths) != info:
        raise ValueError('the editor or one of its library trees changed')
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()
