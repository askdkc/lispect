# Lispect · macOS 13+ · Apple silicon

展開したフォルダで次のコマンドを実行してください。
Run this command in the extracted folder.

```sh
./install.sh
```

新しいターミナルで `lispect` を起動し、`(quit)` または `:quit` で終了します。
Run `lispect` in a new terminal. Type `(quit)` or `:quit` to exit.

[詳細 / Guide](docs/arm64.md)


Apple Silicon 用のスタンドアロン配布物では、対応する Emacs 31.1.90 のソースディレクトリで実行してください。既存の Emacs は不要です。
In the standalone package, run these commands in the supported Emacs 31.1.90 checkout. The new editor generates its own bootstrap data.

```sh
lispect compile . --plan
lispect compile .
open "../Lispect Emacs.app"
```

[Emacs の変換と再開手順](docs/emacs-macos.ja.md)

[詳細 / Guide](docs/arm64.md)
