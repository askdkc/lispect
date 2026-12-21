# Lispect native kit for Apple silicon

This kit contains the native compiler, its runtime and the Lispect source
for rebuilding both. The executable is locally ad hoc signed. It is intended
for macOS 13 or later on Apple silicon. Run the following in this directory.

~~~sh
./lispect eval '(+ 20 22)'
./lispect build compiler/lispect.lisp -o second
PATH=/nonexistent ./second build compiler/lispect.lisp -o third
cmp second third
~~~

The expression prints 42. Recompiling the compiler alone reuses the runtime.
To compile the runtime from source too, install Apple Command Line Tools
and run the following in this directory.

~~~sh
work=$(mktemp -d)
./lispect run bootstrap/build.lisp ./lispect "$work"
"$work/b/first" eval '(+ 20 22)'
~~~

The bootstrap driver builds two generations from scratch and compares
their runtime and compiler images byte for byte. It leaves the second
compiler at "$work/b/first". The bootstrap uses Apple's assembler and linker.
Only the runtime compiler accepts the low-level operations in runtime/*.lisp.

Use trusted inputs. Lispect programs can run processes and access files.
Z3 is needed for verification. The optional C, packed, Metal, shared library,
parallel and MLX components are available in the full repository.
