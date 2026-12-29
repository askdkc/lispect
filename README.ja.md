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
```

D-Bus 対応版で `E_ABI` が出た場合は、v0.13.2 以降に更新して同じコマンドを再実行してください。既存の本体を確認し、ELN 生成から再開します。

[Emacs の事前準備](docs/emacs-macos.ja.md) · [詳細ガイド](GUIDE.ja.md) · [Windows](docs/binaries.md#windows) · [Downloads](https://github.com/askdkc/lispect/releases/latest)
