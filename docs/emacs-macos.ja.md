# macOS で Lispect を使って Emacs をビルドする

Apple シリコン搭載の Mac で、Lispect の `tools` にパスを通して実行します。

```sh
wget https://github.com/emacs-mirror/emacs/archive/refs/tags/emacs-31.1.90.tar.gz
tar zxvf emacs-31.1.90.tar.gz
cd emacs-emacs-31.1.90
lispect emacs build
sudo cp -a nextstep/Emacs.app /Applications/
```

既存の `/Applications/Emacs.app` を残す場合は、最後のコピー先を `/Applications/LispectEmacs.app` に変更してください。

## 初回の準備

Command Line Tools をインストール済みの Mac で、Lispect リポジトリのルートから実行します。

```sh
brew install wget autoconf texinfo gcc libgccjit gnutls tree-sitter pkgconf
make bootstrap
export PATH="$PWD/tools:$PATH"
```
