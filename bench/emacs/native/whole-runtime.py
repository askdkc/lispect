"""Rotate existing Emacs executables over one fixed headless workload suite."""
import argparse
import csv
import hashlib
import json
import math
import os
from pathlib import Path
import runpy
from statistics import median
import subprocess
import tempfile
import time

SCRIPT = Path(__file__).with_suffix('.el').resolve()
STATS = runpy.run_path(str(SCRIPT.parents[2] / "native/optimizer_stats.py"))
TASKS = ('startup', 'navigate', 'edit', 'regexp', 'replace', 'parse', 'read',
         'utf8', 'bytecode', 'hash', 'sort', 'json', 'gc', 'keyboard')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def editor_inputs(paths):
    """The executable alone does not identify the dump or lazy bindings."""
    trees = {}

    def identify(root, pattern):
        root = root.resolve(strict=True)
        if root not in trees:
            entries = [(str(p.relative_to(root)), digest(p)) for p in sorted(root.rglob(pattern))]
            if not entries:
                raise ValueError(f"empty library tree: {root}")
            trees[root] = dict(files=len(entries), sha256=hashlib.sha256(json.dumps(entries).encode()).hexdigest())
        return trees[root]

    inputs = {}
    for key, exe in paths.items():
        work = exe.parent.parent
        if (work / "captured").is_file() and (work / "native-lisp").is_dir():
            inputs[key] = dict(dump_sha256=digest(exe.with_name(exe.name + ".pdmp")),
                               captured_sha256=digest(work / "captured"),
                               bytecode=identify(work / "lisp", "*.elc"),
                               native=identify(work / "native-lisp", "*.eln"))
            metadata = work / "build.json"
            if metadata.is_file():
                build = json.loads(metadata.read_text())
                if build["executable"] != digest(exe) or build["dump"] != inputs[key]["dump_sha256"]:
                    raise ValueError(f"stale build metadata in {work}")
                inputs[key].update(backend=build["backend"], units_sha256=build["manifest"])
    return inputs


def environment(exe, home):
    env = {k: v for k, v in os.environ.items() if not k.startswith(('LISPECT', 'EMACS', 'XDG_'))}
    env.update(HOME=home, LC_ALL='C')
    work = exe.parent.parent
    if (work / 'captured').is_file() and (work / 'native-lisp').is_dir():
        env.update(EMACSDATA=str(work / 'etc'), EMACSDOC=str(work / 'etc'),
                   EMACSPATH=str(exe.parent), EMACSLOADPATH=str(work / 'lisp'),
                   EMACSNATIVELOADPATH=str(work / 'native-lisp'))
    return env


def measure(exe, home):
    env = environment(exe, home)
    def run(*args):
        return subprocess.check_output([exe, '-Q', '--batch', *args], env=env, stderr=subprocess.PIPE, text=True, timeout=90)
    start = time.perf_counter()
    version = run('--eval', '(princ emacs-version)')
    times = {'startup': (time.perf_counter() - start) * 1000}
    if version != '31.1.90':
        raise ValueError(version)
    # Time the very same invocation, including fixture construction, explicit
    # collections between tasks, byte compilation, printing and process exit.
    start = time.perf_counter_ns()
    batch = subprocess.run([exe, '-Q', '--batch', '-l', SCRIPT], env=env, capture_output=True,
                           timeout=90, check=True)
    wall = (time.perf_counter_ns() - start) / 1e6
    values = {'stderr_sha256': hashlib.sha256(batch.stderr).hexdigest()}
    for line in batch.stdout.decode().splitlines():
        if not line:
            continue
        key, ms, result = line.split('\t')
        if key == 'check':
            values[ms + '-buffer'] = result
        else:
            if key in times or float(ms) <= 0:
                raise ValueError(line)
            times[key] = float(ms)
            values[key] = result
    if tuple(times) != TASKS:
        raise ValueError(f'missing workloads: {times.keys()}')
    return times, values, wall


def replay(paths):
    """Run two fresh NS sessions per editor, reversing both orders."""
    script = SCRIPT.parent.parent / 'core/daily.el'
    samples = {'standard': [], 'candidate': []}
    frames, checks = {}, {}
    with tempfile.TemporaryDirectory() as home:
        for reverse in (False, True):
            for key in (reversed(samples) if reverse else samples):
                out = Path(home) / f'{key}-{int(reverse)}.tsv'
                exe = paths[key]
                env = {k: v for k, v in environment(exe, home).items() if not k.startswith('LP_DAILY_')}
                env['LP_DAILY_OUT'] = str(out)
                if reverse:
                    env['LP_DAILY_REVERSE'] = '1'
                subprocess.run([exe, '-Q', '-l', script], cwd=home, env=env,
                               check=True, capture_output=True, timeout=180)
                with out.open() as data:
                    frame = data.readline().strip()
                    if not frame.startswith('# 31.1.90 ns ') or frames.setdefault(key, frame) != frame:
                        raise ValueError(f'unexpected GUI frame: {frame}')
                    values = {}
                    for row in csv.DictReader(data, delimiter='\t'):
                        case = row['task'] + '-' + row['variant']
                        if (case in values or int(row['n']) != 600 or
                                checks.setdefault(case, row['sha256']) != row['sha256']):
                            raise ValueError(f'inconsistent replay: {case}')
                        values[case] = dict(p50_ms=float(row['p50_ms']), p95_ms=float(row['p95_ms']),
                                            gcs=int(row['gcs']), mode=row['mode'])
                if len(values) != 14 or values.keys() != checks.keys():
                    raise ValueError('incomplete GUI replay')
                samples[key].append(values)
    for case in checks:
        if len({s[case]['mode'] for group in samples.values() for s in group}) != 1:
            raise ValueError(f'major mode mismatch: {case}')
    times = {k: {case: median(s[case]['p50_ms'] for s in group) for case in checks}
             for k, group in samples.items()}
    ratios = {case: times['candidate'][case] / times['standard'][case] for case in checks}
    return dict(script='bench/emacs/core/daily.el', script_sha256=digest(script),
                frames=frames, buffers_sha256=checks, samples=samples,
                median_p50_ms=times, elapsed_over_standard=ratios,
                geometric_mean_ratio=math.exp(sum(map(math.log, ratios.values())) / len(ratios)))


def compare(paths, rounds):
    hashes = {k: digest(p) for k, p in paths.items()}
    inputs = editor_inputs(paths)
    rows = {k: [] for k in paths}
    sessions = {k: [] for k in paths}
    expected = None
    orders = STATS['schedule'](paths, rounds)
    with tempfile.TemporaryDirectory() as home:
        for i, order in enumerate(orders, -1):
            for key in order:
                times, values, wall = measure(paths[key], home)
                if expected is None:
                    expected = values
                if values != expected:
                    raise ValueError(f'{key} result mismatch: {values.items() ^ expected.items()}')
                if i >= 0:
                    rows[key].append(times)
                    sessions[key].append(wall)
    if any(digest(p) != hashes[k] for k, p in paths.items()):
        raise ValueError('executable changed during timing')
    if editor_inputs(paths) != inputs:
        raise ValueError('editor dump or library changed during timing')
    stats = {key: {task: median(row[task] for row in data) for task in TASKS} for key, data in rows.items()}
    ratios = {key: math.exp(sum(math.log(stats['standard'][task] / data[task]) for task in TASKS)
                            / len(TASKS)) for key, data in stats.items()}
    # Startup runs in a separate process. Give both a time-weighted total
    # and an equal-weight ratio over the same 13 in-process workloads.
    tasks = TASKS[1:]
    totals = {key: median(sum(row[t] for t in tasks) for row in data) for key, data in rows.items()}
    speeds = {key: math.exp(sum(math.log(stats['standard'][t] / data[t]) for t in tasks) / len(tasks))
              for key, data in stats.items()}
    def comparisons(tag, control):
        def series(key):
            if tag == 'session':
                return sessions[key]
            if tag == 'in_process':
                return [sum(row[t] for t in tasks) for row in rows[key]]
            return [row[tag] for row in rows[key]]
        return STATS['paired'](series(control), series('candidate'))
    paired = {control: {tag: comparisons(tag, control) for tag in (*TASKS, 'in_process', 'session')}
              for control in paths if control != 'candidate'}
    return dict(rounds=rounds, executable_sha256=hashes, editor_inputs=inputs, workload_sha256=digest(SCRIPT),
                warmup_order=orders[0], orders=orders[1:], elapsed_over=paired,
                results=expected, median_ms=stats, speed_vs_standard=ratios,
                median_session_ms={k: median(values) for k, values in sessions.items()}, session_ms=sessions,
                median_in_process_ms=totals, in_process_geomean_speed=speeds, samples_ms=rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('standard', type=Path)
    parser.add_argument('candidate', type=Path)
    parser.add_argument('--before', type=Path)
    parser.add_argument('--llvm', type=Path, help='also time the Lispect editor built with checked LLVM')
    parser.add_argument('--rounds', type=int, default=6)
    parser.add_argument('--gui', action='store_true', help='also replay GUI events in existing NS editors')
    args = parser.parse_args()
    paths = {'standard': args.standard, 'candidate': args.candidate}
    if args.before:
        paths['before'] = args.before
    if args.llvm:
        paths['llvm'] = args.llvm
    if args.rounds < 1 or args.rounds % len(paths):
        parser.error('rounds must be a positive multiple of the number of executables')
    paths = {k: v.resolve(strict=True) for k, v in paths.items()}
    report = compare(paths, args.rounds)
    if args.gui:
        report['replay'] = replay(paths)
        if any(digest(v) != report['executable_sha256'][k] for k, v in paths.items()):
            raise ValueError('executable changed during replay')
    print(json.dumps(report, indent=2))
