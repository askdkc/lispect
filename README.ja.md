# Lispect

[English](README.md) · 日本語

Lispect は静的型付きの Lisp コンパイラです。

## インストール · macOS (Apple silicon) / Linux (x86_64)

```sh
curl -fsSL https://raw.githubusercontent.com/askdkc/lispect/main/install.sh | bash
```

新しいターミナルで `lispect` が使えます。Linux でコードを実行するには Clang が必要です。

## macOS で Emacs をビルド

Emacs 31.1.90 のソースを展開したフォルダで実行します。

```sh
lispect emacs cross all
```

[Emacs の事前準備](docs/emacs-macos.ja.md) · [詳細ガイド](GUIDE.ja.md) · [Windows](docs/binaries.md#windows) · [Downloads](https://github.com/askdkc/lispect/releases/latest)
