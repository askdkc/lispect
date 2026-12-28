"""Check equal outputs, then compare per-launch quantiles in milliseconds."""
import csv
import sys
from pathlib import Path
from statistics import median


def read(path, suite):
    values, checks = {}, {}
    with path.open() as f:
        if suite in ('daily.tsv', 'long', 'whole'):
            checks['frame'] = f.readline().strip()
            for row in csv.DictReader(f, delimiter='\t'):
                name = row['task'] + '-' + row['variant']
                checks[name] = row['mode'], row['n'], row['sha256']
                if row['n'] != ('6000' if suite != 'daily.tsv' else '600'):
                    raise ValueError(path)
                for p in ('p50', 'p95', 'p99'):
                    values[name + '-' + p] = float(row[p + '_ms'])
        else:
            for name, *fields in csv.reader(f, delimiter='\t'):
                if name == 'frame':
                    checks[name] = fields
                    continue
                checks[name] = fields[1]
                values[name] = float(fields[0])
                if name == 'latency':
                    values['p95'], values['p99'] = map(float, fields[2:4])
    if len(values) != {'daily.tsv': 42, 'long': 3, 'whole': 3, 'scans': 9, 'gui.tsv': 10}[suite]:
        raise ValueError(path)
    return values, checks


def php_report(work, reference):
    """Keep the GC counts alongside p99 so rank crossings remain visible."""
    out = csv.writer(sys.stdout, delimiter='\t', lineterminator='\n')
    out.writerow(['suite', 'app', 'launch', 'n', 'p50_ms', 'p95_ms', 'p99_ms',
                  'gcs', 'max_no_gc_ms', 'gc_step_p50_ms'])
    for suite in ('daily.tsv', 'long', 'whole'):
        expected = None
        for app in (reference, 'Lispect'):
            for n in range(1, 5):
                path = work / f'{app}.{n}.{suite}'
                _, checks = read(path, suite)
                if expected is not None and expected != checks:
                    raise ValueError(f'Output mismatch in {path}')
                expected = checks
                with path.open() as f:
                    if f.readline().split()[-1] != 'gc=800000':
                        raise ValueError(f'Unexpected GC threshold in {path}')
                    row, = [r for r in csv.DictReader(f, delimiter='\t')
                            if r['task'] == 'php' and r['variant'] == 'normal']
                out.writerow([suite, app, n, *(row[k] for k in
                              ('n', 'p50_ms', 'p95_ms', 'p99_ms', 'gcs',
                               'max_no_gc_ms', 'gc_step_p50_ms'))])


def compare(work, reference):
    out = csv.writer(sys.stdout, delimiter='\t', lineterminator='\n')
    out.writerow(['suite', 'metric', 'previous_ms', 'candidate_ms', 'previous_runs_ms',
                  'candidate_runs_ms'])
    for suite, count in [('scans', 5), ('gui.tsv', 4), ('daily.tsv', 4), ('long', 4), ('whole', 4)]:
        expected = None
        launches = []
        for app in [reference, 'Lispect']:
            group = []
            for n in range(1, count + 1):
                path = work / f'{app}.{n}.{suite}'
                data, checks = read(path, suite)
                if expected is not None and expected != checks:
                    raise ValueError(f'Output mismatch in {path}')
                expected = checks
                group.append(data)
            launches.append(group)
        for name in launches[0][0]:
            samples = [[run[name] for run in group] for group in launches]
            out.writerow([suite, name, *(f'{median(x):.4f}' for x in samples),
                          *(','.join(map(str, x)) for x in samples)])


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser()
    parser.add_argument('work', type=Path)
    parser.add_argument('reference', nargs='?', default='Previous')
    parser.add_argument('--php', action='store_true')
    args = parser.parse_args()
    (php_report if args.php else compare)(args.work, args.reference)
