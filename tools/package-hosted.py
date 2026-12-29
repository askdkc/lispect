"""Package the tested Linux or Windows compiler, then run the extracted copy."""
import hashlib
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
WINDOWS = os.name == 'nt'
COMPILER = 'lispect.exe' if WINDOWS else 'lispect'
RUNNER = 'Rosetta.exe' if WINDOWS else 'rosetta'
TARGET = 'windows-x86_64' if WINDOWS else 'linux-x86_64'


def check(cwd, expected, *command):
    env = os.environ.copy()
    env.pop('LISPECT_RUNTIME_DIR', None)
    result = subprocess.check_output(command, cwd=cwd, env=env, text=True).strip()
    if result != expected:
        raise SystemExit(f'{command} returned {result!r}, expected {expected!r}')
    print(*command, '=>', result)


def stage(folder, compiler):
    folder.mkdir()
    for name in ('LICENSE', 'examples/closures.lisp', 'examples/verified.lisp',
                 'compiler/lispect.lisp'):
        dest = folder / name
        dest.parent.mkdir(exist_ok=True)
        shutil.copy2(name, dest)
    if WINDOWS:
        # The bootstrap compiler uses -O0. Ship its optimized rebuild.
        subprocess.run([compiler, 'build', 'compiler/lispect.lisp', '-o', folder / COMPILER],
                       check=True)
        shutil.copy2('target/windows/Rosetta.exe', folder)
        for name in ('lispect.h', 'lispect-windows.h', 'lispect-win-argv.h'):
            shutil.copy2(Path('compiler') / name, folder)
    else:
        shutil.copy2('compiler/lispect.h', folder / 'compiler')
        shutil.copy2(compiler, folder)
        shutil.copy2('target/linux-vm/runner', folder / RUNNER)
        (folder / 'bin').mkdir()
        shutil.copy2('tools/linux-launcher.sh', folder / 'bin/lispect')
        subprocess.run(['sh', 'tools/package-installer.sh', folder / 'install.sh'], check=True)
    shutil.copy2('docs/binaries.md', folder / 'README.md')


def main():
    os.chdir(ROOT)
    if platform.machine().lower() not in ('amd64', 'x86_64') or platform.system() not in ('Linux', 'Windows'):
        raise SystemExit('Run this on the x86-64 target host')
    compiler = ROOT / 'target' / ('windows' if WINDOWS else 'x86_64') / COMPILER
    reported = subprocess.check_output([compiler, '--version'], text=True).strip()
    match = re.fullmatch(r'lispect ([0-9]+\.[0-9]+\.[0-9]+)', reported)
    if not match:
        raise SystemExit(f'Unexpected version: {reported}')
    name = f'lispect-{match[1]}-{TARGET}'
    dist = ROOT / 'target/dist'
    dist.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dist.parent) as tmp:
        stage(Path(tmp) / name, compiler)
        archive = Path(shutil.make_archive(str(dist / name), 'zip' if WINDOWS else 'gztar',
                                           root_dir=tmp, base_dir=name))
        verify = Path(tmp) / 'test extraction'
        shutil.unpack_archive(archive, verify)
        root = verify / name
        cli = root / COMPILER
        check(root, reported, cli, '--version')
        repl = subprocess.run([cli], cwd=root, input='(quit)\n:help\n', text=True,
                              capture_output=True, check=True, timeout=30)
        if repl.stdout or repl.stderr:
            raise SystemExit(f'Expected a silent REPL exit: {repl.stdout!r} {repl.stderr!r}')
        print('REPL (quit) passed')
        check(root, '42', cli, 'eval', '(+ 20 22)')
        check(root, 'verified 10 obligations', cli, 'verify', 'examples/verified.lisp')
        check(verify, '42', cli if WINDOWS else root / 'bin/lispect',
              'run', root / 'examples/closures.lisp')
        if not WINDOWS:
            home = verify / 'home'
            env = dict(os.environ, HOME=str(home), SHELL='/bin/bash')
            for _ in range(2):
                subprocess.run([root / 'install.sh'], cwd=verify, env=env, check=True)
            check(verify, '42', home / '.local/bin/lispect', 'eval', '(+ 20 22)')
            if (home / '.bashrc').read_text().count('.local/bin') != 1:
                raise SystemExit('Expected a single PATH entry')
        seed = ROOT / 'target' / ('windows' if WINDOWS else '') / 'seed.arm64'
        check(root, '42', root / RUNNER, seed, 'eval', '(+ 20 22)')
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    Path(str(archive) + '.sha256').write_bytes(f'{digest}  {archive.name}\n'.encode('ascii'))
    print(digest, archive.name)


if __name__ == '__main__':
    main()
