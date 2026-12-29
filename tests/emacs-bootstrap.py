"""Check native byte compiler behavior in isolated, fresh processes."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

cli = argparse.ArgumentParser(description=__doc__)
cli.add_argument("work", type=Path)
cli.add_argument("reference", type=Path, nargs="?")
cli.add_argument("--installed", type=Path)
args = cli.parse_args()
work = args.work.resolve()
build = work / 'build'
exe = args.installed.resolve() if args.installed else work / 'Lispect.app/Contents/MacOS/Emacs'
reference = args.reference.resolve() if args.reference else None
flags = ['-Q', '--batch', '--eval', '(setq native-comp-jit-compilation nil max-lisp-eval-depth 4200)']


def compile_file(emacs, source):
    subprocess.run([emacs, *flags, '-f', 'batch-byte-compile', source],
                   check=True, cwd=tmp, env=env)
    return source.with_suffix('.elc').read_bytes()


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    env = {k: v for k, v in os.environ.items() if not k.startswith('EMACS')}
    env.update(HOME=tmp, LC_ALL='C')
    for index, name in enumerate(('macroexp', 'cconv', 'byte-opt', 'bytecomp')):
        original = build / 'lisp/emacs-lisp' / (name + '.el')
        replay = build / 'byte-compile' / f'{index:04}.elc'
        assert replay.read_bytes() == original.with_suffix('.elc').read_bytes()
        assert (build / 'sites' / f'{index:04}.tsv').stat().st_size
        source = root / original.name
        shutil.copyfile(original, source)
        actual = compile_file(exe, source)
        assert actual.startswith(b';ELC'), name
        if reference:
            source.with_suffix('.elc').unlink()
            expected = compile_file(reference, source)
            # The inline lambda inside hash-table-values refers to its
            # documentation in the exporting app's original subr-x.elc.
            def relocated(data, binary):
                owner = binary.parent.parent / 'Resources/lisp/emacs-lisp/subr-x.elc'
                return data.replace(os.fsencode(owner), b'@subr-x.elc')
            assert relocated(expected, reference) == relocated(actual, exe), name

    check = """(progn
      (require 'bytecomp)
      (require 'byte-opt)
      (require 'subr-x)
      (dolist (name '(byte-compile-file byte-compile-lambda byte-compile-inline-expand
                      byte-optimize-lapcode autoloadp string-remove-prefix))
        (unless (subr-native-elisp-p (symbol-function name))
          (error "Expected native compiler function %s" name)))
      (dolist (name '(autoloadp string-remove-prefix))
        (let ((fn (symbol-function name)))
          (unless (byte-code-function-p (lispect--compiler-function name))
            (error "Missing optimizer template %s" name))
          (unwind-protect
              (progn
                (fset name (symbol-function 'byte-optimize-lapcode))
                (unless (eq (symbol-function name) (lispect--compiler-function name))
                  (error "Stale optimizer template %s" name)))
            (fset name fn)))))"""
    subprocess.run([exe, *flags, '--eval', check], check=True, cwd=tmp, env=env)

    # The expansion must survive loading the resulting file in a new
    # process without subr-x or a dependency on the build directory.
    probe = root / 'client.el'
    probe.write_text(""";;; -*- lexical-binding: t; -*-
(eval-when-compile (require 'subr-x))
(defun lp-client (x)
  (pcase x
    ((pred stringp) (string-remove-prefix "prefix-" x))
    (_ (hash-table-values x))))
""")
    compile_file(exe, probe)
    check = """(let ((ht (make-hash-table)))
      (puthash 'key 3 ht)
      (garbage-collect)
      (unless (and (not (featurep 'subr-x))
                   (equal (lp-client "prefix-ok") "ok")
                   (equal (lp-client ht) '(3))
                   (not (featurep 'subr-x)))
        (error "Unexpected dependency on subr-x")))"""
    subprocess.run([exe, *flags, '-l', probe.with_suffix('.elc'), '--eval', check],
                   check=True, cwd=tmp, env=env)
print('Bootstrap replay, native compiler, inline templates and isolated client passed')
