# Lispect x86-64

Extract the entire archive and keep its headers with the compiler.
Only run programs you trust. Lispect programs can launch subprocesses.

Type `(quit)` or `:quit` to exit the REPL.

## Linux

Install the latest release with one command.

```sh
curl -fsSL https://raw.githubusercontent.com/askdkc/lispect/main/install.sh | bash
```

If you already extracted this archive, run `./install.sh` here instead.
Open a new terminal. Install Clang to build or run programs and Z3 for proofs.
To test directly from the archive, run these commands in the extracted folder.

```sh
./bin/lispect eval '(+ 20 22)'
./bin/lispect verify examples/verified.lisp
./bin/lispect build examples/closures.lisp -o closures
./closures
```

## Windows

Use 64-bit Windows 10 (1803+) or Windows 11. Install Zig and Z3 on PATH,
or set `LISPECT_ZIG` and `LISPECT_Z3` to their executable paths.
Keep the three .h files next to lispect.exe.

```powershell
.\lispect.exe eval '(+ 20 22)'
.\lispect.exe verify examples/verified.lisp
.\lispect.exe build examples/closures.lisp -o closures.exe
.\closures.exe
```

The expression and the closures example each print `42`. Type checking
with `check` works without a compiler or solver. The compiler source
is in `compiler/lispect.lisp`. The included `rosetta` or `Rosetta.exe`
runner can execute trusted ARM64 Mach-O programs built by Lispect.
