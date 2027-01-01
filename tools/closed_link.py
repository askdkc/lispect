"""Shared checks for closed native executables on Darwin."""
from hashlib import sha256
import re
import subprocess


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def run(*args):
    subprocess.run(args, check=True)


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def symbols(obj):
    """Return externally linkable definitions, preserving the binding class."""
    result = {}
    for line in output('nm', '-nm', obj).splitlines():
        row = re.fullmatch(r'[0-9a-f]+ \(([^)]*)\) (.*?)external (?:\[[^]]+\] )?_(\S+)', line)
        if row and 'non-' not in row[2]:
            if row[3] in result:
                raise ValueError('ambiguous object definition')
            result[row[3]] = (row[1], row[2].strip())
    return result


def check_link(provider, objects, dependencies, private):
    # A compiler-created shared specialization is eligible only when
    # private to this image, with exactly one definition in the link.
    supplied = symbols(provider)
    others = [symbols(path) for path in objects]
    unresolved = set(output('nm', '-u', provider).split()) if private else set()
    for name in dependencies:
        if any(name in other for other in others):
            raise ValueError('competing definition in closed link: ' + name)
        if (name in private and name not in supplied and '_' + name not in unresolved and
                not any('_' + name in output('nm', '-u', p).split() for p in objects)):
            # The frontend may inline a shared SIL thunk into the
            # strong provider, with no relocatable symbol left to bind.
            # Never use this exception for a public entry point.
            continue
        section, binding = supplied.get(name, ('', ''))
        if (section != '__TEXT,__text' or
                (binding and not (binding == 'weak private' and name in private))):
            raise ValueError('unproved definition in closed link: ' + name)


def source_check(originals):
    if any(digest(src) != fingerprint for src, fingerprint in originals.items()):
        raise ValueError('source changed during compilation')


def destinations(paths, inputs):
    used = list(inputs)
    for out in paths:
        if (not out.name or not out.parent.is_dir() or out.is_symlink() or
                (out.exists() and not out.is_file()) or any(
                    out.resolve() == src.resolve() or (out.exists() and src.exists() and out.samefile(src))
                    for src in used)):
            raise ValueError('invalid output: ' + str(out))
        used.append(out)
