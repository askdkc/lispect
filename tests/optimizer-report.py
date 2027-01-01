"""Exercise the compiler option parser, actual artifacts and solver transport."""
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LP = Path(sys.argv[1]).resolve(strict=True)
BASE = ROOT/'bench/solid/volume.lisp'
TWO = ROOT/'bench/solid/two-holes.lisp'
RULE = 'interval.two-exclusions'
NATIVE = platform.system() == 'Darwin' and platform.machine() == 'arm64'
ARM = ['--arm64'] if NATIVE else ['--c']


def invoke(*args, env=None, error=None, data=b''):
    p = subprocess.run([LP, *args], env=env, input=data, capture_output=True, timeout=90)
    if error:
        assert p.returncode == 1 and error.encode() in p.stderr and not p.stdout, (args, p)
    else:
        assert not p.returncode and not p.stderr, (args, p.stderr[:300])
    return p.stdout


def region(path):
    report = json.loads(path.read_text())
    assert report['schema'] == 1 and len(report['regions']) == 1
    item = report['regions'][0]
    assert item['rule_version'] == 1 and item['executed'] == 'unknown'
    assert item['numerics'] == 'bitexact' and item['arithmetic'] == 'i64-wrap'
    return item


def option_tests(work):
    report = work/'proof log.json'
    plain = invoke('emit-c', BASE)
    assert invoke('emit-c', '--opt-report', report, BASE) == plain
    row = region(report)
    assert row['matched'] and row['authorized'] and row['emitted']
    assert row['obligations'] == {'expected': 9, 'passed': 9}
    assert row['region'] == 'function-0/fold-0' and row['path'] == 'lispect/c'
    assert row['selected'] == 'interval' and row['rule'] == 'interval.projection'
    # Even when the report option is active this ordinary sum is not
    # the validated interval worker. Its high bits must survive intact.
    wide = b'(print (fold (i 0 16) (a 0) (+ a (* i 4294967299))))'
    other = work/'wide.json'
    without = invoke('emit-c', '--jobs', '4', '-', data=wide)
    with_log = invoke('emit-c', '--jobs', '4', '--opt-report', other, '-', data=wide)
    assert without == with_log and region(other)['decision'] == 'fallback'
    assert invoke('run', '--c', '--jobs', '4', '-', data=wide) == b'515396075880\n'
    for flags in [
        ['--opt-in', 'unregistered'], ['--disable-rule', 'missing'],
        ['--opt-in', RULE, '--no-interval'], ['--no-interval', '--opt-in', RULE],
        ['--opt-in', RULE, '--disable-rule', RULE], ['--disable-rule', RULE, '--opt-in', RULE],
        ['--opt-report', '-'], ['--opt-report', 'line\nbreak'], ['--opt-report', ''],
        ['--opt-report', work/'a', '--opt-report', work/'b'],
        ['--shared', '--opt-in', RULE], ['--arm64-reference', '--opt-in', RULE],
        ['--lang', 'cl', '--opt-in', RULE],
    ]:
        invoke('build', *flags, BASE, '-o', work/'no', error='E_USAGE')
    assert not (work/'no').exists()
    for option in ['--opt-report', '--opt-in', '--disable-rule']:
        invoke('emit-c', BASE, option, error='E_USAGE')
    # The run boundary belongs to the program.
    assert invoke('run', '-', '--opt-report', 'x', data=b'(print (arg 0))') == b'--opt-report\n'
    original = report.read_bytes()
    dest = work/'old binary'
    dest.write_bytes(b'old')
    link = work/'symlink'
    link.symlink_to(dest)
    for path in [dest, report, link, BASE, work/'absent'/'log']:
        invoke('build', *ARM, '--opt-report', path, BASE, '-o', dest, error='E_USAGE')
    assert dest.read_bytes() == b'old' and report.read_bytes() == original
    directory = work/'sub'
    directory.mkdir()
    for alias in (work/'output', directory/'..'/'output'):
        invoke('build', *ARM, '--opt-report', alias, BASE, '-o', work/'output', error='E_USAGE')
        assert not (work/'output').exists()
    invoke('build', *ARM, '--opt-report', work/'bad-source', '-', '-o', dest,
           data=b'(print (+ 1 "x"))', error='E_TYPE')
    assert dest.read_bytes() == b'old' and not (work/'bad-source').exists()
    for name, flags in [('ordinary', []), ('stopped', ['--no-interval'])]:
        target = work/name
        invoke('build', *ARM, *flags, BASE, '-o', target)
        previous = target.read_bytes()
        log = work/(name+'.json')
        invoke('build', *ARM, *flags, BASE, '--opt-report', log, '-o', target)
        assert previous == target.read_bytes()
        assert region(log)['authorized'] == (not flags)
    print('P1b option contracts, unchanged code and preserved destinations passed')


def proof_tests(work):
    enabled = ['--opt-in', RULE]
    base = invoke('emit-c', '--no-interval', TWO)
    assert base == invoke('emit-c', TWO)
    assert base == invoke('emit-c', '--disable-rule', RULE, TWO)
    invoke('optimize', TWO, error='E_UNSUPPORTED')
    out = work/'two.json'
    output = invoke('emit-c', *enabled, *enabled, '--opt-report', out, TWO)
    assert b'w_root20(' in output and output != base
    row = region(out)
    assert row['rule'] == RULE and row['authorized'] and row['selected'] == 'interval'
    proof = work/'proof.json'
    smt = invoke('emit-proof', *enabled, '--opt-report', proof, TWO,
                 env={**os.environ, 'PATH': '/nonexistent'})
    assert smt.count(b'(reset)') == 9 and not region(proof)['authorized']
    # No instrumentation can cause a second solver call. Wrap the
    # real solver without changing its input, stdout or exit status.
    solver = Path(shutil.which('z3')).resolve(strict=True)
    marker = work/'calls'
    proxy = work/'z3'
    proxy.write_text('#!/bin/sh\necho once >> "$COUNTER"\nexec "$SOLVER" "$@"\n')
    proxy.chmod(0o700)
    isolated = {**os.environ, 'PATH': str(work), 'COUNTER': str(marker), 'SOLVER': str(solver)}
    assert output == invoke('emit-c', *enabled, TWO, '--opt-report', work/'trace', env=isolated)
    assert marker.read_text().splitlines() == ['once']
    # Fake replies are used only to test rejection, in an isolated path.
    pair = 'sat\nunsat\n'
    for k, reply in enumerate([pair*8, pair*9+'sat\n', pair*3+'sat\nunknown\n'+pair*5,
                               'unsat\nunsat\n'+pair*8, pair*8+'sat\nsat\n', 'bogus\n', '']):
        proxy.write_text("#!/bin/sh\n/bin/cat >/dev/null\nprintf '%s' '" + reply + "'\n")
        path = work/f'refused{k}'
        assert invoke('emit-c', *enabled, TWO, '--opt-report', path, env=isolated) == base
        item = region(path)
        assert item['matched'] and not item['authorized'] and item['selected'] == 'original'
        invoke('optimize', *enabled, TWO, env=isolated, error='E_PROOF')
    print('P2a exact solver responses, original fallback and single proof request passed')


with tempfile.TemporaryDirectory(prefix='lispect-observation-') as tmp:
    option_tests(Path(tmp))
    if '--p1-only' not in sys.argv:
        proof_tests(Path(tmp))
