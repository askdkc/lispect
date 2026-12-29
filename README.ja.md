# Lispect

[English](README.md) · 日本語

Lispect は静的型付きの Lisp コンパイラです。AI エージェントがバグを直したときに、**再発を防ぐ条件をコードに書き残せます**。

たとえば、パーセント値を 0〜100 に収める関数なら、[範囲内の値はそのまま返す](GUIDE.ja.md#同じバグが再発したらビルドを止める)という条件です。
次のエージェントが修正の経緯を知らなくても、その条件を破る変更を加えると検証付きビルドが止まります。

## インストール · macOS (Apple silicon) / Linux (x86_64)

```sh
curl -fsSL https://raw.githubusercontent.com/askdkc/lispect/main/install.sh | bash
```

新しいターミナルで `lispect` を実行すると対話モード（REPL）が始まります。`(quit)` または `:quit` で終了します。Linux でコードを実行するには Clang が必要です。

## macOS で Emacs をビルド

Emacs 31.1.90 のソースを展開したフォルダで実行します。

```sh
lispect emacs cross all
lispect emacs install
```

アプリは `~/Applications/Lispect Emacs 31.app` に入ります。既存のアプリは上書きしません。

[Emacs の事前準備](docs/emacs-macos.ja.md) · [詳細ガイド](GUIDE.ja.md) · [Windows](docs/binaries.md#windows) · [Downloads](https://github.com/askdkc/lispect/releases/latest)
