# Lispect · macOS 13+ · Apple silicon

展開したフォルダで次のコマンドを実行してください。
Run this command in the extracted folder.

```sh
./install.sh
```

新しいターミナルで `lispect` を起動し、`(quit)` または `:quit` で終了します。
Run `lispect` in a new terminal. Type `(quit)` or `:quit` to exit.

[詳細 / Guide](docs/arm64.md)


Emacs 31.1.90 のソースからアプリを作る場合は、まず `--plan` で入力と出力先を確認してください。
To build an app from Emacs 31.1.90 sources, check the inputs and destination first.

```sh
lispect compile "$EMACS_SOURCE" --plan
lispect compile "$EMACS_SOURCE" -o "$HOME/Applications/Lispect Emacs.app"
```

Set `EMACS_SOURCE` to the source directory. The build needs an existing Emacs for data generation.
Use `--bootstrap PATH` if it is outside your PATH.

[Emacs の変換と再開手順](docs/emacs-macos.ja.md)

[詳細 / Guide](docs/arm64.md)
