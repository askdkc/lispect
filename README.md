# Lispect

English · [日本語](README.ja.md)

Lispect is a **statically typed Lisp designed for formal verification in the age of AI coding**.
As AI agents rewrite code, it becomes harder for reviewers to check by hand that every change preserves the design intent.
With Lispect, you can write specifications alongside your code and prove at build time that the updated program still satisfies them.
The compiler checks ownership and borrowing for memory safety and produces fast native binaries.

[Design philosophy](GUIDE.md#design-philosophy) · [How verification works](GUIDE.md#how-lispect-works) · [Benchmarks](GUIDE.md#benchmarks)

## Install · macOS (Apple silicon) / Linux (x86_64)

```sh
curl -fsSL https://raw.githubusercontent.com/askdkc/lispect/main/install.sh | bash
```

In a new terminal, run `lispect` to start the REPL. Type `(quit)` or `:quit` to exit. Running code on Linux requires Clang.

## Build Emacs on macOS

Open the Emacs 31.1.90 source directory in your terminal. If you built Emacs with Lispect 0.13.2 or earlier, rebuild it to apply the startup fix.

1. Move or delete the old build directory `../lispect-emacs31` if it exists. Lispect creates it automatically.
2. If `~/Applications/Lispect Emacs 31.app` exists, quit the app and move or delete it. The installer will not overwrite it.
3. Build, install and launch Emacs.

```sh
lispect emacs cross all
lispect emacs install
open "$HOME/Applications/Lispect Emacs 31.app"
```

[Emacs prerequisites](docs/arm64.md#build-emacs) · [Full guide](GUIDE.md) · [Windows](docs/binaries.md#windows) · [Downloads](https://github.com/askdkc/lispect/releases/latest)
