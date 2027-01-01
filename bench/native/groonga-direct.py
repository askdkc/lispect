"""Incrementally link the pinned Groonga 16.1.8 port from a direct Lispect build.

Ninja is queried for existing object paths only. New C and native units are
emitted with an empty PATH. The Darwin linker resolves system dependencies.
"""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import platform
import re
import runpy
import shlex
import subprocess
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
PORT = ROOT / 'ports/groonga-16.1.8'
BIND = runpy.run_path(str(ROOT / 'tools/groonga-objects.py'))
SMOKE = runpy.run_path(str(ROOT / 'tests/groonga-smoke.py'))
LIB = 'libgroonga.0.0.0.dylib'
PATCHED = set(BIND['IMPORTS']) | {'ii.cpp.o', 'logger.c.o'}
UNITS = ('abi.lisp', 'select.c', 'load.c', 'query-log.s')


def digest(data):
    return sha256(data).hexdigest()


def file_hash(path):
    return digest(path.read_bytes())


def signature(*items):
    return digest(json.dumps(items, sort_keys=True, default=str).encode())


def same(path, expected):
    return path.is_file() and not path.is_symlink() and file_hash(path) == expected


def write_changed(path, data, stage):
    if not same(path, digest(data)):
        tmp = stage / 'next'
        tmp.write_bytes(data)
        tmp.replace(path)


def command(base, target):
    raw = subprocess.check_output(['ninja', '-C', base, '-t', 'commands', target], text=True)
    argv = shlex.split(raw.splitlines()[-1])
    if (argv[:2] != [':', '&&'] or argv[-2:] != ['&&', ':'] or '-o' not in argv or
            argv[argv.index('-o') + 1] != target):
        raise ValueError('unsupported Ninja link command for ' + target)
    objects = [(base / p).resolve(strict=True) for p in argv if p.endswith('.o')]
    libraries = [p for p in argv if p.startswith('/') and p.endswith(('.dylib', '.tbd'))]
    if not objects or any(base not in p.parents for p in objects):
        raise ValueError('expected object files under base')
    return objects, libraries


def source_root(base):
    for row in (base / 'CMakeCache.txt').read_text().splitlines():
        if row.startswith('CMAKE_HOME_DIRECTORY:INTERNAL='):
            source = Path(row.split('=', 1)[1])
            if (source / 'base_version').read_text().strip() == '16.1.8':
                return source
    raise ValueError('Groonga 16.1.8 required')


def verify(base):
    if platform.machine() != 'arm64' or platform.system() != 'Darwin':
        raise ValueError('this port requires Darwin ARM64')
    source = source_root(base)
    for name, value in json.loads((PORT / 'sources.json').read_text()).items():
        if file_hash(source / name) != value:
            raise ValueError('Groonga source mismatch: ' + name)
    config = (base / 'config.h').read_text()
    if re.search(r'^\s*#\s*define\s+(GRN_WITH_MEMORY_DEBUG|CASCADE_DELETE_LEXICON)\b', config, re.M):
        raise ValueError('unsupported in-memory layout')
    # Also reject bitcode, mixed compiler commands and changed optimization levels.
    return SMOKE['check_build'](base, '--optimized')


def compile_changed(unit, directory, stage, previous):
    outputs = {}
    compiler = file_hash(unit)
    for name in UNITS:
        source = PORT / name
        inputs = [source]
        if name.endswith('.c'):
            inputs.extend(sorted(PORT.glob('*.h')))
        key = signature(compiler, [(p.name, file_hash(p)) for p in inputs])
        out = directory / (name + '.o')
        stamp = directory / (name + '.json')
        old = json.loads(stamp.read_text()) if stamp.is_file() else previous.get(name, {})
        if old.get('input') != key or not same(out, old.get('object')):
            if source.suffix == '.c':
                dest = stage / 'program'
                argv = ['--compile-c', stage, source, '--no-clang', '-c']
            else:
                dest = stage / 'part.o'
                argv = ['--unit' if source.suffix == '.lisp' else '--asm', source, dest]
            subprocess.run([unit, *argv], check=True, env={'PATH': '/nonexistent'})
            BIND['layout'](dest.read_bytes())
            dest.replace(out)
            print('emitted', name)
        outputs[name] = {'input': key, 'object': file_hash(out)}
        write_changed(stamp, json.dumps(outputs[name]).encode(), stage)
    return outputs


def symlink(path, source):
    if path.is_symlink() and path.resolve() == source.resolve():
        return
    if path.exists() or path.is_symlink():
        raise ValueError('conflicting link: ' + str(path))
    path.symlink_to(source if source.parent != path.parent else source.name)


def link(target, args, objects, stage, old):
    inputs = signature(args, [(p, file_hash(p)) for p in objects])
    if old.get('input') != inputs or not same(target, old.get('output')):
        new = stage / target.name
        subprocess.run(['/usr/bin/ld', '-o', new, *objects, *args], check=True)
        subprocess.run(['/usr/bin/codesign', '--verify', new], check=True)
        new.replace(target)
        print('linked', target.name)
    return {'input': inputs, 'output': file_hash(target)}


def build(base, dest, unit):
    base = base.resolve(strict=True)
    dest = dest.resolve()
    if dest == base or base in dest.parents or dest in base.parents:
        raise ValueError('use separate source and output trees')
    counts = verify(base)
    main, dependencies = command(base, 'lib/' + LIB)
    cli, cli_libs = command(base, 'src/groonga')
    if (len(main) != 207 or len(set(main)) != len(main) or len(cli) != 1 or
            any(sum(o.name == name for o in main) != 1 for name in PATCHED)):
        raise ValueError('unexpected Groonga library objects')
    sdk = next(Path(p).parents[2] for p in dependencies if p.endswith('/usr/lib/libz.tbd'))
    version = json.loads((sdk / 'SDKSettings.json').read_text())['Version']
    common = ['-arch', 'arm64', '-platform_version', 'macos', version, version,
              '-syslibroot', sdk, '-headerpad_max_install_names']
    dest.mkdir(parents=True, exist_ok=True)
    lib = dest / 'lib'
    src = dest / 'src'
    working = dest / 'objects'
    for path in (lib, src, working):
        if path.is_symlink():
            raise ValueError('expected real output directory: ' + str(path))
        path.mkdir(exist_ok=True)
    stamp = dest / 'build.json'
    old = json.loads(stamp.read_text()) if stamp.is_file() else {}
    metadata = {'backend': 'Lispect ARM64', 'version': '16.1.8', 'base': counts,
                'compiler': file_hash(unit), 'bindings': file_hash(ROOT / 'tools/groonga-objects.py'),
                'source_manifest': file_hash(PORT / 'sources.json'), 'config': file_hash(base / 'config.h')}
    with TemporaryDirectory(dir=dest) as temporary:
        stage = Path(temporary)
        objects = []
        for original in main:
            if original.name in PATCHED:
                obj = working / original.name
                write_changed(obj, BIND['prepare'](original.name, original.read_bytes()), stage)
                objects.append(obj)
            else:
                objects.append(original)
        metadata['units'] = compile_changed(unit, working, stage, old.get('units', {}))
        objects.extend(working / (source + '.o') for source in UNITS)
        name = '@rpath/libgroonga.0.dylib'
        args = [*common, '-dylib', '-install_name', name, '-rpath', '/opt/homebrew/lib',
                '-unexported_symbol', '_lp_*', '-unexported_symbol', '_lsp_*',
                *dependencies, '-lc++', '-lSystem']
        metadata['library'] = link(lib / LIB, args, objects, stage, old.get('library', {}))
        for alias in ('libgroonga.0.dylib', 'libgroonga.dylib'):
            symlink(lib / alias, lib / LIB)
        # The CLI imports the stable libgroonga.0 ABI. It is independent of
        # changes inside the library and is linked only once per location.
        args = [*common, '-rpath', lib, '-rpath', '/opt/homebrew/lib',
                lib / LIB, *cli_libs, '-lSystem']
        metadata['cli'] = link(src / 'groonga', args, cli, stage, old.get('cli', {}))
        symlink(dest / 'plugins', base / 'plugins')
        write_changed(stamp, (json.dumps(metadata, indent=2) + '\n').encode(), stage)
    return metadata


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('base', type=Path, help='existing direct Release Ninja tree')
    parser.add_argument('dest', type=Path, help='incremental port directory')
    parser.add_argument('--unit', type=Path, default=ROOT / 'target/arm64/lispect-unit')
    args = parser.parse_args()
    result = build(args.base, args.dest, args.unit.resolve(strict=True))
    print('Groonga direct ARM64', result['library']['output'])
