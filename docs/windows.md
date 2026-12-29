# Lispect on Windows x86-64

Extract the whole archive on 64-bit Windows 10 (1803 or later) or
Windows 11. Keep the three runtime headers beside `lispect.exe`.
Open PowerShell in the extracted directory.

| Task | Required on Windows |
| --- | --- |
| `check`, `describe`, ordinary `emit-c` | `lispect.exe` |
| `verify`, `--verified`, `--safe` or theorem checks | Z3 on PATH |
| `eval`, REPL evaluation, `run`, serial `build` | Zig on PATH and the runtime headers |
| Run a compiled program or a trusted ARM64 program with Rosetta | No compiler required |

Programs that call Z3 or build more programs need the corresponding
tools at runtime. The archive does not include Zig or Z3. To use explicit
paths instead of PATH, set the environment variables below to executable
filenames, without command-line flags.

```powershell
$env:LISPECT_ZIG = 'C:\Tools\zig\zig.exe'
$env:LISPECT_Z3 = 'C:\Tools\z3\bin\z3.exe'
```

## Compile and verify programs

```powershell
.\lispect.exe check .\closures.lisp
.\lispect.exe eval '(+ 20 22)'
.\lispect.exe verify .\verified.lisp
.\lispect.exe run .\script.lisp 2
.\lispect.exe build --verified .\verified.lisp -o .\verified.exe
.\verified.exe
```

The expression evaluates to `42`. The countdown prints `2`, `1` and
`Go!`. The verified executable prints `42` and `9223372036854775807`.
The compiler uses the serial C backend and invokes Zig to link a Windows
x86-64 executable. Use an output name ending in `.exe`. To relocate the
headers, set `LISPECT_RUNTIME_DIR` to the folder containing `lispect.h`,
`lispect-windows.h` and `lispect-win-argv.h`. This also applies to programs
that invoke the compiler services from another folder.

The runtime launches executable files with a Unicode argument vector,
without a command shell. Give `run-process` a full path, a relative path
such as `.\tool.exe`, or a name on PATH. An empty command name starts
the current Lispect program again. The result node contains the exit
status as its tag, then separate stdout and stderr text children. A
missing executable returns status 127. The Z3 service sends SMT-LIB to
`z3.exe -in -smt2` and converts CRLF to LF. An unavailable solver yields
`unknown` for optional probes and a solver error for required proofs.

## Run existing ARM64 programs

```powershell
.\Rosetta.exe .\closures.arm64
.\Rosetta.exe .\script.arm64 2
.\Rosetta.exe .\mix.arm64 100003
.\closures.exe
```

The first and last commands print `42`. The checksum is `215712715143825`.
Pass a trusted, thin ARM64 Mach-O executable from the standard Lispect
backend as the first argument. Further arguments go to the program.
Rosetta.exe reads the Lispect program section, translates instructions
into an in-memory instruction stream and interprets it. The file must fit
within 64 MiB and its program section within 4 MiB.

The executables are unsigned. Treat input as native code. Both the
compiler and the runner can start child processes with your privileges.
The runner does not validate every memory access. Arbitrary macOS apps,
custom runtime images, Metal, MLX, shared library and parallel builds,
persistent REPL history and commands requiring Unix tools are outside
the supported Windows workflow.

## Test the extracted kit

Run `.\rosetta-windows.ps1 -RuntimeOnly` for the examples, compiler
type check, subprocess tests and missing-solver behavior. Run
`.\rosetta-windows.ps1` with Zig and Z3 available for the full test.
It also checks valid and invalid proofs, evaluation, argument forwarding,
a verified build in a path with spaces and preservation of that output
when a subsequent build fails.
Use `.\rosetta-windows.ps1 -SelfHost` to also rebuild the compiler from
the bundled `lispect.lisp` and test evaluation and verification with it.

## Build on a development machine

From an Apple silicon checkout with Python 3.9+, Make, Apple Command Line
Tools and Zig on PATH, run `make windows-kit`. The archive is
`target/windows/Lispect-Windows-x86_64.zip`. Use `make windows-x86_64`
for just the compiler, headers and runner. This target also works with
the x86-64 Linux bootstrap prerequisites and Zig.

To deliver a standalone Windows program from an ARM64 executable, use
the static translator on the development machine.

```sh
tools/lispect build examples/closures.lisp -o target/closures.arm64
tools/lispect rosetta target/closures.arm64 --target windows -o target/closures.exe
```
