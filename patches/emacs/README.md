# Emacs compiler fixes

These patches target the Lispect compiler sources used in the Emacs 31.1.90
startup test build. The base of this branch uses a Python importer and
Emacs's C implementation of Flist, so neither patch applies to that tree.

* `0001` keeps the module-level definition check from rejecting a basic
  block named `define_symbol.exit` inside a function. Its test imports a
  branch to that block. Later importers that already handle labels while
  inside a function can skip this patch.
* `0002` makes the generated Flist return nil for nonpositive counts before
  reading its argument array. The regression test passes -1 and a null
  pointer, matching the empty-list behavior needed during bootstrap.

On the matching compiler checkout, run `git apply --check` with each patch
path before applying it. Run `python3 -B tests/emacs-import.py` for the
importer and `make test-emacs-core EMACS_SOURCE=/path/to/emacs-31.1.90`
for the primitive checks.
