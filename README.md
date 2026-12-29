# Lispect

English · [日本語](README.ja.md)

Lispect is a statically typed Lisp compiler.

## Install · macOS (Apple silicon) / Linux (x86_64)

```sh
curl -fsSL https://raw.githubusercontent.com/askdkc/lispect/main/install.sh | bash
```

Open a new terminal to use `lispect`. Running code on Linux requires Clang.

## Build Emacs on macOS

Run this in the extracted Emacs 31.1.90 source folder.

```sh
lispect emacs cross all
```

[Emacs prerequisites](docs/arm64.md#build-emacs) · [Full guide](GUIDE.md) · [Windows](docs/binaries.md#windows) · [Downloads](https://github.com/askdkc/lispect/releases/latest)
