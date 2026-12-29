# Lispect

English · [日本語](README.ja.md)

Lispect is a statically typed Lisp compiler. When an AI coding agent fixes a bug, it can **write the rule behind the fix into the code**.

For example, a function that limits percentages to 0–100 must [leave every value in that range unchanged](GUIDE.md#make-a-regression-fail-the-build).
The next agent may never see the original conversation. If its changes break the rule, Lispect stops the verified build.

## Install · macOS (Apple silicon) / Linux (x86_64)

```sh
curl -fsSL https://raw.githubusercontent.com/askdkc/lispect/main/install.sh | bash
```

In a new terminal, run `lispect` to start the REPL. Type `(quit)` or `:quit` to exit. Running code on Linux requires Clang.

## Build Emacs on macOS

Run this in the extracted Emacs 31.1.90 source folder.

```sh
lispect emacs cross all
```

If a D-Bus build stopped at `E_ABI`, upgrade to v0.13.2 or later and rerun the same command to resume ELN generation.

[Emacs prerequisites](docs/arm64.md#build-emacs) · [Full guide](GUIDE.md) · [Windows](docs/binaries.md#windows) · [Downloads](https://github.com/askdkc/lispect/releases/latest)
