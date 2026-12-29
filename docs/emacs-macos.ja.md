# macOS で Lispect を使って Emacs をビルドする

## 初回の準備

Command Line Tools をインストールした Apple シリコン搭載の Mac で、
Lispect リポジトリのルートから実行します。

```sh
brew install wget autoconf texinfo gcc libgccjit gnutls tree-sitter pkgconf
make bootstrap
mkdir -p "$HOME/temp/emacs"
(
  cd "$HOME/temp/emacs" || exit 1
  wget https://github.com/emacs-mirror/emacs/archive/refs/tags/emacs-31.1.90.tar.gz
  tar zxvf emacs-31.1.90.tar.gz
)
```

すでにソースがある場合はダウンロードと展開を省略し、以下の `src` にその場所を指定してください。

## 本体と Elisp の変換をまとめて検証する

Lispect リポジトリのルートで、展開したままの Emacs 31.1.90 と新しい出力先を指定します。
両方のパスには空白を含めず、別々のディレクトリにしてください。末尾は並列数で、省略時は 6 です。

```sh
src="$HOME/temp/emacs/emacs-emacs-31.1.90"
tools/lispect emacs cross all "$src" target/emacs31 6
```

[tools/emacs-cross](../tools/emacs-cross) は macOS ARM64 用です。対象の C とヘッダーの
ハッシュを確認し、移植済みの部分は直接 Lispect でコンパイルします。残りの本体は下記の低水準の形式に変換します。作業用コピーで標準版と移植版を
ビルドし、両方の ERT とバッファの出力を照合します。移植版の ABI で編集コマンドを生成し、Elisp の互換性と
割り当て回数を検査し、入力ツリー内のテキスト形式の `.el` を一括コンパイルします。

| モード | 出力先と用途 |
| --- | --- |
| `prepare` | 新規。`generated/core.lisp`、ARM64 オブジェクト、LLVM IR、ホスト側のソースを生成して単体試験を実行 |
| `core` | 新規。さらに `Standard.app` と `Lispect.app` をビルドして検証 |
| `all` | 新規。本体のビルドから ELN 生成まで実行 |
| `eln` | 既存の `Lispect.app` を使い、Elisp の検査と差分ビルドを実行 |

```sh
tools/emacs-cross eln "$src" target/emacs31
```

`eln/manifest.tsv` には各ファイルの直接コンパイル件数と Emacs 側で評価する件数が残ります。
テスト用の入力も含むため、生成した ELN 群はアプリに一括で読み込みません。
本体の未移植部分には C と Objective-C が残ります。動的ライブラリの読み込みと端末パラメーター処理は
`generated/posix.lisp` に変換し、移植版のリンクから `dynlib.o` と `terminfo.o` を除外します。

## 本体の変換結果を確認して再コンパイルする

`cross core` と `cross all` は、今回の構成でリンクする Emacs の `src` 配下の C・Objective-C
について、Clang がマクロとレイアウトを解決した後の関数本体を低水準の Lispect に変換します。
Lispect コンパイラは分岐で受け渡す値の型と個数を検査し、LLVM IR を生成します。
変換時には境界検査の追加とアドレス計算の `inbounds`・`nuw` 属性の除去を許容し、
元の命令と分岐先を照合します。不一致や未対応の関数があればビルドを停止します。

`target/emacs31/units` に、各モジュールの `.lisp`、処理した関数の一覧 `manifest.tsv`、
リンカーの出力 `temacs.map`、シンボルとの照合結果 `linked.tsv` が残ります。
最適化後に名前が残らない関数もあるので、変換件数とシンボル一致件数は別々に確認してください。

```sh
make emacs-core
tools/lispect emacs rebuild-units target/emacs31/units target/recompiled 6
```

この再コンパイルに必要な入力ファイルは `objects.txt` と各 `.lisp` です。出力先には新しい
ディレクトリを指定します。生成するのは本体のオブジェクト群です。アプリ全体の構築には
上記の `cross all` を使ってください。

### 低水準 Lispect のメモリ検査

`lispect-unit` は関数ごとにスタック領域と、`malloc`、`xmalloc`、`xzalloc`、
`calloc`、`xcalloc` の戻り値を追跡します。アドレスの加算、ポインタと整数の直接変換、
分岐での値の合流をたどり、次の誤りを LLVM への出力前に検出します。

* サイズと位置が判明した領域の範囲を越える読み書きとメモリコピー
* スタックアドレスの返却、スタック領域や領域途中のアドレスの解放
* 分岐やループを経由した二重解放、解放後やスタック領域の寿命外のアクセス

分岐ごとに異なる領域を確保する場合、すべての入力の確保元とサイズを追跡できれば、
ポインタと同じ `phi` または `select` の経路で先頭アドレス、要素数、要素サイズと
解放の可否を引き継ぎます。スタック領域とヒープ領域の両方を使う関数では、
ヒープ側を選んだときだけ先頭アドレスの解放を許可します。

確保元とサイズを追跡でき、位置や長さが実行時に決まる場合は、Lispect が読み書きや
`memcpy`、`memmove`、`memset` の直前に境界検査を生成します。コピー元とコピー先を
個別に確認し、長さゼロの操作を許可します。`free` と `xfree` に渡すアドレスの位置が
未確定の場合も確保元と照合します。違反時は ARM64 のトラップ命令でプロセスを停止します。
未保存の編集内容を失う可能性があります。

`make emacs-core` の後に `python3 tests/emacs-unit.py target/arm64/lispect-unit`
で正常例と拒否例を確認できます。

低水準の形式は ABI 宣言、外部呼び出し、生ポインタ操作を保持します。信頼できる入力だけを
使ってください。外部から渡されたポインタ、メモリから再取得した別名、一部の入力しか追跡できない合流、
サイズが分からない構造体、追跡できない整数演算を経たアドレスなどは検査しきれません。
合流前の別名と合流後のポインタ間で寿命の変化が伝わらない場合もあります。分岐条件同士の相関も解析しないため、
実行されない経路のエラーを報告する場合があります。

## C ソースを使わずにアプリを再構築する

最初に `cross core` または `cross all` を実行した環境で、ビルドに使った作業ディレクトリを
`export` に渡します。出力先には新しいディレクトリを指定します。

```sh
tools/lispect emacs export target/emacs31 target/kit31 6
```

この段階で同梱の gnulib と補助ツールを変換し、ダンプ作成用のパスを相対化します。
`target/kit31` には本体 83 モジュール、gnulib 86 モジュール、補助ツール用 8 モジュールの
低水準 Lispect、移植済みの処理に使う Lispect ソース、Elisp ソース、画像、文書データなどが入ります。
元の実行ファイル、オブジェクト、ダンプ、ELN、Elisp バイトコードは含みません。

次の手順では Emacs の元のチェックアウトは不要です。信頼できるキット、同じ版の Lispect
リポジトリ、Apple の開発ツールと対応する Homebrew ライブラリを用意してください。
`kit.json` にはエクスポートした環境のリンク設定が入るため、別の環境で使うときは
ライブラリのパスとバージョンを確認してください。キットの配布時には元のライセンスと
ソース提供条件も確認してください。

```sh
make emacs-core emacs-module
tools/lispect emacs rebuild target/kit31 target/rebuilt31 6
python3 tests/emacs-kit.py target/kit31 target/rebuilt31
tools/lispect emacs install target/rebuilt31 "$HOME/Applications/Lispect Emacs 31.app"
```

`rebuild` は Lispect の各ソースをコンパイルし、補助プログラムと `temacs` をリンクします。
生成した `temacs` と Elisp ソースから初期ダンプを作り、Emacs のバイトコンパイラで
1,640 ファイルを再生成します。初期ダンプから展開済みの関数を抽出し、配布用ダンプの
`site-load` 時点で定義元、引数の数、対話指定、対象モードを照合します。
`emacs/preload.lisp` が選んだ関数に加え、バイトコンパイラの変換記録から
同じ条件を満たす定義を抽出します。後者は同じファイルに同名の記録が複数ある場合に
除外し、対応する `defalias` の位置とハッシュを検証して `build/captured.tsv` に
対応関係を残します。両方を Lispect の `eln-preload` でコンパイルします。

コンパイル時だけ使える `defsubst` のうち、ソースの宣言とバイトコンパイラの
展開指定を確認できた関数は `build/inline.el` に記録します。呼び出し側の ELN に
非公開の関数として組み込み、元のライブラリを読み込まずに実行できます。

31.1.90 の検証環境では初期ダンプからの 3,239 件と変換記録からの 861 件を合わせ、
4,100 関数を 41 個の ELN にまとめました。これらは `-Q` でも有効です。対象一覧は
`build/selected.sexp` に残ります。起動後に各関数のネイティブコードの所在、
引数の数、対話指定、コマンドの対象モード、元のライブラリへの参照を検査します。
起動時に有効になる編集コマンド 9 個は別の ELN に入ります。

### バイトコンパイラ自身の変換

初期化に必要な `macroexp.el`、`cconv.el`、`byte-opt.el`、`bytecomp.el` は、
まず依存順にコンパイルします。次に各ファイルを別のプロセスで再コンパイルし、
変換記録を収集します。最初の出力と `build/byte-compile/0000.elc` から
`0003.elc` までの対応するファイルがバイト単位で一致しない場合は停止します。
31.1.90 では 311 件の記録から、既に初期ダンプで選んだ関数を除く 266 件を追加しました。

バイトコンパイラがソース位置を付けたシンボルを扱うため、Lispect の `eq` は
同一オブジェクトなら直ちに真を返し、位置付きシンボルの可能性がある場合は
Emacs の `eq` で `symbols-with-pos-enabled` の動的な設定を反映します。

`defsubst` の展開用バイトコードはダンプまたは `lispect/inline.dat` に保存します。
遅延読み込みのライブラリの展開データは 1,532 件です。
ネイティブ関数の同一性を確認してからバイトコンパイラに渡すので、関数の再定義後に
古い本体が展開されるのを防げます。入れ子の関数の説明文は元のライブラリの
`.elc` を参照します。`tests/emacs-bootstrap.py` は新しいプロセスで4ファイルを
再コンパイルし、標準版を指定した場合は説明文の参照先のアプリパスを揃えて出力を比較します。

### 起動後に読み込むライブラリ

`rebuild` はバイトコンパイル時に展開された関数と、対応する `defalias` の
位置、長さ、ハッシュを記録します。初期化済みライブラリを除き、対応する関数を
ライブラリごとに `eln-library-batch` でコンパイルします。31.1.90 の検証では
1,407 ライブラリの 47,843 関数が対象です。`build/libraries.tsv` には定義位置と
引数・対話指定・対象モードを記録します。

コンパイル時にだけ必要なライブラリを `(eval-when-compile (require '...))` で
明示した場合、呼び出し先の `defsubst` 宣言と展開指定を照合します。元のバイトコードに
シンボルが残っていなければ、呼び出し側の `lib-*.inline.el` に定義を抽出し、
その ELN 内の非公開関数にします。今回の検証では 33 ライブラリにこの処理を適用しました。
複雑な読み込み式の展開は対象外です。

起動時の関数には対話コマンド 1,025 件と可変長引数の関数 104 件、起動後のライブラリには
それぞれ 11,104 件と 1,844 件が含まれます。これらの分類には重複があります。
`interactive` の指定が空または固定の文字列の場合は、引数を読み取るプロンプトと
対象モードを引き継ぎます。引数を式で計算する場合は、その式を独立した引数なしの
ネイティブ関数にします。Emacs の対話呼び出しがこの関数を実行するため、
通常の関数呼び出しやライブラリの読み込みでプロンプトが出ることはありません。
この変換を適用したコマンドは起動時に 289 件、ライブラリに 1,842 件あります。
一覧では `:lispect-computed` と記録し、実行時の検査で引数計算と本体が同じ ELN に
属することを確認します。未対応の式を含むコマンドは元の形式を維持します。

浮動小数点数や、入れ子のベクトル、ドット対もリテラルとして読み込みます。
循環する定数や、読み戻せないオブジェクトを含む定数は自動変換の対象外です。
`setq`、`while`、`save-excursion`、`save-current-buffer`、`save-restriction`
も、それぞれの内部の式が変換可能なら対象に含めます。

バイトコンパイラが通常の関数呼び出しとして出力したシンボルを定義ごとに記録し、
後で定義される関数や自動ロード対象も呼び出せるようにします。マクロ展開が作った
未登録の一時変数には、同じ名前の別の変数と区別できるように個別の名前を割り当てます。
`catch` は Emacs の `internal_catch` にネイティブ関数を渡して実行します。
単一のエラーハンドラーを持つ `condition-case` と `unwind-protect` も、
内部の式を変換できる場合に対象となります。

字句束縛の関数内で `let`、`let*` が動的に束縛する変数は、元のコンパイル環境から
判定して中間コードの `(declare (lispect-special ...))` に記録します。Lispect は
その変数に対して Emacs の現在のスレッドで `specbind` を呼び、スコープを抜けると
元の値を復元します。`tests/emacs-special.el` では、ダンプから復元した関数と
ライブラリの関数を入れ子で呼び、GC、通常の復帰、例外、`throw` の各経路を確認します。

### 無名関数とクロージャ

ライブラリの変換時には、Emacs の `cconv` が生成した `internal-make-closure` と
`internal-get-closed-var` を Lispect でコンパイルします。捕捉した値を元の順序で渡し、
変数の参照番号はコンパイル時に検査します。複数の関数が同じ変数を書き換える場合は、
Emacs が用意したセルを共有します。`unwind-protect` では、すでに関数に変換された
後始末を Emacs の巻き戻し処理に登録します。

外側の変数を捕捉する場合、関数本体はネイティブコードで、引数を束ねる部分は
Emacs の `apply-partially` に依存します。クロージャにはユニット番号と
エントリー名を持たせ、同一ビルドの子プロセスから関数を引き直せるようにします。
起動時に復元するユニットには負の番号を割り当て、遅延読み込み用の番号と区別します。
別ビルド間での保存形式の互換性は保証しません。`tests/emacs-closures.py` で
変数の共有、名前の隠蔽、GC、後始末、引数の数、子プロセスへの引き継ぎを検査します。

### 配布用ファイルの検証

配布用の `.elc` では、対象の関数本体を元の定義位置で `lispect--fn` に置き換えます。
置換範囲のハッシュを照合し、後続の説明文へのオフセットと初期化処理の順序を保ちます。
最初の対象関数が定義される時点で、同梱の `native-lisp/<版>/lispect/lib-*.eln` を
読み込みます。関数は匿名のネイティブ関数として保持されるので、デバッガなどでは
内部名が表示されることがあります。`.elc` はこのアプリのローダーと ELN に依存します。
未対応の定義は引き続き元の形式で動作します。

`build/definitions.tsv` は、配布先の `.elc` を実行せずに読み、トップレベルの
`defalias` と起動時の一覧を照合した結果です。列は分類、ソースの相対パス、定義名です。
`library` は遅延読み込み、`preloaded` はダンプ側でネイティブ化した定義、
`dump-only` はダンプにあって単独のバイトコード定義に対応しなかった関数です。
`bytecode` はこれらを除いた直接のバイトコード関数で、今回の検証では 2,364 件でした。
`macro` と `other` は別に集計します。初期化時に式を実行して作られる関数や、
関数の内部の無名関数の総数を示す一覧ではありません。

```sh
cut -f1 target/rebuilt31/build/definitions.tsv | sort | uniq -c
awk -F '\t' '$1=="bytecode" {print $2}' target/rebuilt31/build/definitions.tsv | sort | uniq -c | sort -rn
```

同じ版の標準 Emacs がある場合は、`tests/emacs-kit.py` の第 3 引数にその実行ファイルを
指定すると、起動時に読み込む対象関数の引数の数、対話コマンドかどうか、空白と改行を正規化した
説明文のほか、文字列処理、ヘルプ、正規表現、暦などの出力例を比較できます。

`eln/manifest.tsv` はキットの実行用 Elisp ツリーを対象とし、上流のテスト用ファイルは
含みません。NUL を含む生成済み Unicode 表は `UNIDATA` として記録し、元のデータをアプリに残します。
混在モードの ELN は検証用として作業ディレクトリに置きます。全 Elisp のネイティブ化や
外部ライブラリの排除は完了していません。

元の Emacs 31.1.90 のソースがある場合は、次のコマンドで上流の ERT を 29 組実行できます。
第 3 引数には、ログを保存する新しいディレクトリを指定します。書き込みが必要な
マクロ展開テストの入力は一時ディレクトリにコピーして使います。

```sh
python3 tests/emacs-upstream.py "$src" target/rebuilt31/Lispect.app/Contents/MacOS/Emacs target/rebuilt31-ert
```

## アプリをインストールする

`cross all` または `rebuild` が成功したら、同じ作業ディレクトリと新しいインストール先を指定します。

```sh
tools/lispect emacs install target/emacs31 "$HOME/Applications/Lispect Emacs 31.app"
```

インストーラーはアプリに `editor/commands.eln` を同梱し、ローカル署名と起動を確認します。
この ELN には `simple.el`、`replace.el`、`subr.el` から抽出し、Lispect で直接コンパイルした
9 個の編集コマンドが入ります。通常起動時にはアプリ内の `site-start.el` が読み込みます。
`-Q` または `--no-site-file` を付けると読み込みを省略できます。

既存のファイルとアプリは上書きしません。別の名前でインストールすれば旧版と併用できます。
検証には信頼できるソースと作業ディレクトリを使用してください。再配置、上書き防止、破損した ELN の
拒否を試験するには `python3 tests/emacs-install.py target/emacs31` を実行します。


## 本体だけをソースディレクトリでビルドする

従来の `emacs build` も使えます。この経路は `nextstep/Emacs.app` を生成します。
上記のインストーラーで使う編集コマンドの生成には `cross all` が必要です。

```sh
export PATH="$PWD/tools:$PATH"
cd "$HOME/temp/emacs/emacs-emacs-31.1.90"
lispect emacs build
open nextstep/Emacs.app
```
