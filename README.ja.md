# Lispect

[English](README.md) · 日本語

Lispect は、AI コーディング時代に向けて設計された **形式検証を備えた静的型付き Lisp** です。
AI がコードを書き換えるたびに、その変更が設計の意図を守っているかを人手で確かめるのは困難です。
Lispect では、守るべき仕様をコードとともに記述し、変更後もその仕様を満たすことをビルド時に証明できます。
コンパイラは所有権と借用を検査してメモリの安全性を守り、高速なネイティブバイナリを生成します。

[設計哲学](GUIDE.ja.md#設計哲学) · [検証の仕組み](GUIDE.ja.md#lispect-の仕組み) · [ベンチマーク](GUIDE.ja.md#ベンチマーク)

## インストール · macOS (Apple silicon) / Linux (x86_64)

```sh
curl -fsSL https://raw.githubusercontent.com/askdkc/lispect/main/install.sh | bash
```

新しいターミナルで `lispect` を実行すると対話モード（REPL）が始まります。`(quit)` または `:quit` で終了します。Linux でコードを実行するには Clang が必要です。

## macOS で Emacs をビルド

ターミナルで Emacs 31.1.90 のソースディレクトリに移動します。Lispect 0.13.2 以前で作った Emacs に起動時の修正を反映するには、再ビルドが必要です。

1. 古い作業ディレクトリ `../lispect-emacs31` があれば、移動または削除します。ビルド時に自動で作成されます。
2. `~/Applications/Lispect Emacs 31.app` があれば、アプリを終了し、移動または削除します。既存のアプリは上書きされません。
3. 以下のコマンドでビルド、インストール、起動を行います。

```sh
lispect emacs cross all
lispect emacs install
open "$HOME/Applications/Lispect Emacs 31.app"
```

[Emacs の事前準備](docs/emacs-macos.ja.md) · [詳細ガイド](GUIDE.ja.md) · [Windows](docs/binaries.md#windows) · [Downloads](https://github.com/askdkc/lispect/releases/latest)
