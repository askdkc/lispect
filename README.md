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

Run this in the extracted Emacs 31.1.90 source folder.

```sh
lispect emacs cross all
lispect emacs install
```

This installs `~/Applications/Lispect Emacs 31.app` and preserves any existing app.

[Emacs prerequisites](docs/arm64.md#build-emacs) · [Full guide](GUIDE.md) · [Windows](docs/binaries.md#windows) · [Downloads](https://github.com/askdkc/lispect/releases/latest)
