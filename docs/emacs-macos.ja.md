# macOS で Lispect を使って Emacs をソースからビルドし、インストールする

Apple シリコン搭載の Mac（macOS 13 以降）で、GNU Emacs 31.1.90 を
`~/Applications/Lispect Emacs.app` にインストールします。既存の `Emacs.app` と併用できます。

この実験版では、Lispect が描画や入力、GC などに使う C・Objective-C の一部を
変換し、残りは通常の Emacs のビルド手順でコンパイルします。
[変換対象と標準版との比較](../bench/emacs/core/README.md)も参照してください。

## 1. 開発ツールを準備する

ターミナルで次のコマンドを実行します。`arm64` と macOS SDK のパスが表示されることを確認します。

```sh
uname -m
xcrun --sdk macosx --show-sdk-path
```

SDK が見つからない場合は `xcode-select --install` を実行し、インストールが終わってから再確認してください。
[Homebrew](https://brew.sh/ja/) は `/opt/homebrew` にインストールしておきます。

```sh
brew --prefix
brew install autoconf texinfo gcc libgccjit gnutls tree-sitter pkgconf
```

## 2. Lispect をビルドする

```sh
git clone https://github.com/askdkc/lispect.git
cd lispect
make bootstrap
target/arm64/lispect eval '(+ 20 22)'
```

すでに Lispect を取得している場合は、そのディレクトリで `make bootstrap` から実行します。
`42` と表示されたら、以降も同じターミナルで Lispect のルートから作業します。

## 3. 対応する Emacs のソースを取得する

変換器は特定のソースに依存します。以下では作業用のディレクトリを新しく作り、
Emacs 31.1.90 のソースを展開します。

```sh
export CORE_WORK="$(mktemp -d "$PWD/target/emacs-core.XXXXXX")"
export EMACS_SOURCE="$CORE_WORK/original"
echo "$CORE_WORK"
mkdir "$EMACS_SOURCE"
curl -fL https://github.com/emacs-mirror/emacs/archive/95cd3d5e8c6d902244cb20bc77b380cd78bb8258.tar.gz \
  -o "$CORE_WORK/emacs.tar.gz"
tar -xzf "$CORE_WORK/emacs.tar.gz" -C "$EMACS_SOURCE" --strip-components=1
manifest="$PWD/bench/emacs/core/source.sha256"
(cd "$EMACS_SOURCE/src" && shasum -a 256 -c "$manifest")
```

全ファイルが `OK` になったら次へ進みます。`FAILED` があれば、ソースの版と変更の有無を確認してください。

## 4. 標準版と Lispect 版をビルドしてテストする

```sh
make build-emacs-core
make check-emacs-apps
```

最初のコマンドは変換結果をテストし、ソースのコピーから `Standard.app` と
`Lispect.app` を作ってローカル署名します。次のコマンドは両方でテストを実行し、
バッファ操作の結果が一致するか確認します。両方のコマンドが成功してから先へ進みます。

ビルドが途中で止まったら、`$CORE_WORK` 内の `configure.log`、`build.log`、
`candidate.log` などを確認してください。`Choose a fresh CORE_WORK` と表示された場合は、
次のコマンドで出力先だけを変え、手順 4 をやり直せます。

```sh
export CORE_WORK="$(mktemp -d "$PWD/target/emacs-core.XXXXXX")"
```

## 5. Lispect 版をインストールして起動する

次のコマンドは自分のユーザー用にアプリをコピーします。同名のアプリがすでにある場合は、
`app` のファイル名を変更してから実行してください。

```sh
app="$HOME/Applications/Lispect Emacs.app"
mkdir -p "$HOME/Applications"
if [ -e "$app" ] || [ -L "$app" ]; then
  echo "コピー先はすでに存在します。別の名前を指定してください。"
else
  ditto "$CORE_WORK/Lispect.app" "$app" &&
    codesign --verify --deep --strict "$app" &&
    "$app/Contents/MacOS/Emacs" -Q --batch --eval '(message "%s" emacs-version)' &&
    open -n "$app" --args -Q
fi
```

`31.1.90` と表示され、初期設定を読み込まずに Emacs が起動すれば完了です。
次回からは Finder でホームフォルダの「アプリケーション」にある
「Lispect Emacs」を開くと、普段の設定で起動できます。
実行時にも Homebrew のライブラリを使うため、ビルド後も残しておいてください。
