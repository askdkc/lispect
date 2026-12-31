# Translate a Lispect ARM64 executable to x86-64

Run the translator from a checkout with Python 3.9 or later. The default
target follows the host OS on Linux, Windows and macOS. Building for Intel
macOS requires the macOS SDK and Clang. The input must
be a trusted thin Mach-O executable built with this checkout's standard
ARM64 backend. The translator never launches the input. The original
Lisp source and a running Lispect compiler are unnecessary for conversion.

```sh
tools/lispect build examples/closures.lisp -o target/closures-arm
tools/lispect rosetta target/closures-arm -o target/closures-intel
file target/closures-intel
```

Run the result on Intel macOS or on Apple silicon with Apple's Rosetta
installed. The example prints `42`. Apple's Rosetta is unnecessary for
building either target.

## Windows

For a single native executable, run
`tools/lispect rosetta target/closures-arm --target windows -o target/closures.exe`
with Zig on PATH. For a collection of existing ARM64 executables, build
[Rosetta.exe](windows.md) once. The [Lispect decoder](../compiler/rosetta.lisp)
parses Mach-O and lowers ARM words to instructions at load time.
The [C runtime](../compiler/rosetta-vm.h) executes them and shares the
static translator's SIMD and service definitions. The runner uses the
Windows services described in the kit documentation.

## Linux

### Build the compiler itself

Run `make linux-x86_64` with Python 3.9+, Make and a host C compiler.
The bootstrap checks the compressed seed against its recorded SHA-256
digest, translates the seed to host C, then rebuilds the compiler from
source. Only the first stage uses compatibility macros for the older
seed. Two successive compilations of the unmodified compiler source
must produce identical C before linking `target/x86_64/lispect`.

On x86-64 Linux the launcher `tools/lispect` selects this executable and
locates the headers in the checkout. Install Clang on the Linux host for
`build`, `run` and `eval`. The compiler uses the hosted C backend.
`check` and `emit-c` also work with the standalone executable.

### Translate a program

The Linux target builds a static x86-64 ELF. On macOS, install Zig
with Homebrew once. The translator finds `zig` on PATH.

```sh
brew install zig
tools/lispect rosetta target/closures-arm --target linux -o target/closures-linux
```

On x86-64 Linux the translator prefers `musl-gcc` or `cc` with static
libc and libm. If Zig is unavailable it also looks for
`x86_64-linux-musl-gcc` or `x86_64-linux-gnu-gcc`. Set `LISPECT_LINUX_CC`
to an x86-64 Linux C compiler executable to override detection.

The resulting program carries its own runtime. Optional external programs
invoked by the application, such as Z3, must be available on the target.
To inspect the generated C or build on another x86-64 host, use
`--emit-c -o target/translated.c`. Compile with the matching
`compiler/rosetta.h` and `compiler/lispect.h`, for example with
`clang -std=c11 -O2 -Icompiler target/translated.c -lm -o target/app`.

## Static translation boundary

The shared input is the linked sequence of ARM64 words in
`__TEXT,__lispect`. The translator lifts this section to C11 once at
build time. It resolves branches, function calls, captured code pointers,
inline strings and byte tables using offsets in the original section.
Local C variables model registers. The host compiler selects instructions
and handles register allocation. NEON operations become lane operations
with explicit widths and signedness. The executable has no instruction
decoder or dependency on Python.

Runtime service calls use the slot order in `compiler/arm64.lisp`.
The bridge uses the C runtime for allocation, tracing, contracts, I/O
and subprocesses. The original Darwin runtime, code signature and linker
shell are discarded. GC timing and live object counts can differ. A
translated compiler uses the hosted C build path, which needs the
matching Lispect headers and Clang on Unix or Zig on Windows.

The format is private to Lispect. Arbitrary ARM64 executables, universal
binaries, GPU code, shared libraries and custom runtime images such as
the SBCL port are outside its scope. Treat input as native code. Format
checks catch malformed sections and unknown instructions but do not
validate every memory access or authenticate the input. Translating a
verified program does not prove the correctness of the translation.

## Tests

On Apple silicon, `make test-rosetta-windows` checks the Windows PE
headers and runs the same Lispect decoder and interpreter built for
the host against ARM64 reference programs. `make test-rosetta-vm`
repeats the interpreter comparisons with an x86-64 Linux build under
Blink. To exercise the Windows executables themselves, run
`rosetta-windows.ps1` from the extracted kit on Windows.

From an Apple silicon checkout with a built compiler, run
`python3 tests/rosetta.py build` to check Intel Mach-O output or
`python3 tests/rosetta.py native` to execute it too.
Use `python3 tests/rosetta.py linux-build` to check Linux ELF output.
On Apple silicon with the Blink x86-64 Linux emulator on PATH, use
`python3 tests/rosetta.py linux-blink` to compare status, stdout and
stderr with the original programs in a temporary filesystem root.
On x86-64 Linux, run the translated executable directly and compare its
exit status, stdout and stderr with the original program.
