# Lispect

[English](README.md) · 日本語

**AI が同じミスを繰り返したら、ビルドを通さない。**

Lispect は、コードを書く AI エージェントと、その変更をレビューする人のための静的型付き Lisp です。
AI がバグを直したら、今後も守るべき条件を修正したコードのそばに書いておきます。
次の変更でその条件が破られると、Lispect は検証付きビルドを止めます。
反例が見つかれば、どんな入力で失敗するのかを AI に伝えます。
セッションやモデル、担当者が変わっても、ルールはコードに残ります。

Lispect は Apple シリコン向けの ARM64 機械語を直接生成します。
コンパイラ、ランタイム、ブートストラップはすべて Lispect で実装しています。
現在のソース版では、条件を満たす数値ループを [NEON 命令で並列に処理](docs/arm64.md#numeric-optimization-in-the-direct-encoder)します。
GPU を使う処理には [Metal](docs/metal.md) と [MLX](docs/mlx.md) を利用できます。
[手書きの C との実行速度の比較](#ベンチマーク)も掲載しています。

## macOS のコマンドとしてインストールする

macOS 13 以降の Apple シリコン搭載 Mac で、[配布版](https://github.com/askdkc/lispect/releases/tag/v0.13.0)を展開し、
`install.sh` があるディレクトリで以下をまとめて zsh に貼り付けます。

```sh
./install.sh
export PATH="$HOME/.local/bin:$PATH"
lispect eval '(+ 20 22)'
```

最後に `42` と表示されれば完了です。`~/.local/share/lispect/releases` に本体と
ツール一式がコピーされ、`~/.local/bin/lispect` から使えます。
`~/.zshrc` に PATH の設定を一度だけ追加するので、次回からは新しいターミナルでも使えます。

## 最新のソースからビルドする

macOS 13 以降の Apple シリコン搭載 Mac に Apple Command Line Tools をインストールし、
リポジトリのルートで次のコマンドを実行します。

```sh
make bootstrap
target/arm64/lispect eval '(+ 20 22)'
target/arm64/lispect build --arm64 bench/mix.lisp -o target/checksum
target/checksum 100000000
```

順に `42`、`214747980183327845` と表示されます。
[ブートストラップ](docs/self-hosting.md)ではランタイムとコンパイラを2世代分ビルドし、
バイナリが1バイト単位で一致することを確認します。証明と区間の自動最適化には Z3 が必要です。

## 型を推論し、メモリアクセスの安全性を検証する

ソース版では、関数の引数や戻り値の型を省略すると、コンパイラが自動で推論します。
ノードを別の変数に束縛したり、グラフに格納したりすると、参照の所有権が移ります。
元の変数を引き続き使いたい場合は、`(share child)` のように明示して同じノードを共有します。
ノードを共有しながら、処理中の変更を防ぐには `with-borrow`、書き込みを一つの参照に限定するには
`with-borrow-mut` を使います。[借用中の参照](examples/borrow.lisp)をスコープ外に持ち出すとコンパイルに失敗します。
移動済みの参照の使用や借用の競合もコンパイル時に検査し、実行時の検査も残します。
ネイティブコードを直接実行する箇所には `unsafe` の明記が必要です。
さらに Z3 を使うと、[サンプル](examples/safe.lisp)のように実行前に検証できます。

```sh
target/arm64/lispect run examples/ownership.lisp
target/arm64/lispect run examples/borrow.lisp
target/arm64/lispect translate --infer examples/safe.lisp
target/arm64/lispect run --safe examples/safe.lisp
```

`translate --infer` で推論した型を確認できます。`--safe` は、子ノードの添字が範囲内にあることや、
先頭の要素を取り出すリストが空でないことなどを証明できなければ、実行を止めます。
ネイティブコードの直接実行や外部プロセスの起動も禁止します。
この例では `empty`、`answer`、`1000000000000000000` が順に表示されます。
ARM64 版は最初の 10 億個の正の奇数の和を定数時間で求めます。
共有ノードや循環参照、クロージャが保持する値は引き続き GC で管理します。
[検証の範囲と制約](docs/verification.md#safe-mode)も確認してください。

## 変更後も仕様と実行結果を確認する

ソース版の [validate](docs/validation.md) は、基準版の定理や契約が残っているかを調べ、
検証付きで新しくビルドしたプログラムを実行します。基準版と期待値は修正対象から独立して管理します。
終了コードが 0 で、JSON の `complete` が `true` の場合に、指定した検査がすべて通っています。

```sh
cp examples/clamp.lisp target/candidate.lisp
target/arm64/lispect --json validate --baseline-file examples/clamp.lisp \
  --requirements examples/clamp.checks --reference target/candidate.lisp
```

## 今のエージェントと回答を推敲する

チャットで「`$lispect-reasoning` を使って回答を検証して」と依頼すると、今のエージェントが
初稿と改稿を書き、Lispect が列挙された前提と結論を一つずつ検証します。
標準で必要なのは `timeout` と ACL2（または Lean 4）です。別のモデルや API キーは不要です。

エージェントは次のように初稿を渡し、検証結果に含まれる指示に従って改稿を提出します。

```sh
target/arm64/lispect --json reasoning - <<'DRAFT'
(answer "4です。" (= (+ 2 2) 4) (premise "2の2倍は4です。" (= (* 2 2) 4)))
DRAFT
```

推敲は標準で1回です。`--loops` で1〜5回を指定できます。証明の対象は列挙された式です。
前提の抜けや式と文章の対応も確認してください。
[スキルの導入方法、推敲の流れ、任意の Ollama・OpenCode 連携](docs/reasoning.md)を参照してください。

## Emacs 本体の C と Objective-C を変換する実験

[macOS で Lispect を使って Emacs をソースからビルドし、インストールする手順](docs/emacs-macos.ja.md)

Emacs 31.1.90 の ELN 生成は Apple シリコンの Darwin 27.2.0 と 27.3.0 に対応しています。
Command Line Tools と Homebrew を用意し、Emacs の tar.gz を展開したディレクトリで
実行します。パスに空白が入らない場所を選んでください。

```sh
brew install autoconf texinfo gcc libgccjit gnutls tree-sitter pkgconf
lispect emacs cross all
```

ソースの隣に `lispect-emacs31` を作り、標準版との比較と ELN の生成を行います。
既存の作業先は上書きしません。別の場所から実行する場合は、ソースのパスだけを指定します。

```sh
EMACS_SOURCE="$HOME/temp/emacs/emacs-emacs-31.1.90"
lispect emacs cross all "$EMACS_SOURCE"
```

ビルド後に Emacs のソースディレクトリから次を実行すると、編集コマンドを同梱して
インストールします。既存のアプリは上書きしません。

```sh
lispect emacs install ../lispect-emacs31 "$HOME/Applications/Lispect Emacs 31.app"
```

`make emacs-core` で Apple シリコン向けの変換器をビルドできます。整数演算を中心とする
関数やメソッドを Lispect に変換し、ARM64 オブジェクトを生成します。
変換済みのキットを作ると、Emacs の C ソースなしで新しい実行ファイルとダンプを生成できます。
[キットの作成と再構築の手順](docs/emacs-macos.ja.md)を参照してください。
[標準版との実測比較と再現方法](bench/emacs/core/README.md)を掲載しています。
200万個の整数を格納したベクターの GC 時間は約44%短縮しました。
文字入力と再描画を合わせた時間はほぼ同じでした。

## Common Lisp と Emacs Lisp をネイティブコンパイルする

このソースツリーからビルドした Lispect では、Common Lisp と Emacs Lisp の
[対応範囲](docs/dialects.md)に収まるスクリプトを、型注釈を加えずにコンパイルできます。
Apple シリコン搭載 Mac で次のコマンドを試してください。

```sh
make bootstrap
target/arm64/lispect build examples/squares.cl -o target/squares-cl
target/arm64/lispect build examples/squares.el -o target/squares-el
target/squares-cl
target/squares-el
```

どちらも `(36 9223372037000250000)` と表示します。実行に SBCL や Emacs は不要です。
`.lisp` は従来どおり Lispect として読みます。Common Lisp の場合は
`target/arm64/lispect run --lang common-lisp program.lisp` と指定します。
共通ランタイムでクロージャ、可変長引数、多倍長整数を扱えます。
マクロと Common Lisp の CLOS は一部に対応しています。
単体実行では Emacs のバッファ操作は使えません。
[互換性試験の結果と制限](bench/compat/README.md)も参照してください。

実行中にファイルやマクロを読み込む場合は、[Common Lisp の実行環境](docs/cl-image.md)を使えます。
`make cl-image` でビルドし、`target/arm64/lispect-cl tests/cl-image/start.cl` で動作を確認できます。
[SBCL の一部を移植](docs/sbcl-port.md)し、世代別 GC と実行中の ARM64 コンパイルに対応しました。
`eval` で受け取った式や、一部の制御構文の本体は実行時にコンパイルします。未対応の機能はエラーになります。
macOS ARM64 では、`lispect-cl` が指定リビジョンの **ANSI Common Lisp テスト全 21,951 件に合格**しました。
テストスイートのリビジョンと実行したテストの確認方法は、[検証記録](docs/ansi-compat-checkpoint.md#2026-12-28-045351-jst--verified-2195121951)を参照してください。
`make sbcl-program` で、対応するプログラムを ARM64 実行ファイルに変換できます。
SBCL との実行時間の比較は、[ベンチマーク結果](bench/sbcl/README.md)を参照してください。

Emacs 31.1.90 の特定の Apple シリコン版では、[実験的な ELN バックエンド](docs/emacs-native.md)で
Emacs 内部の値を直接扱えます。[macOS 版 Emacs での測定](bench/emacs/native/README.md)では、
10万行の単語数集計にかかる時間が 47.93 ms から 25.87 ms に短縮しました。
カーソル移動、1文字入力、再描画を合わせた時間の中央値は、両方とも 0.385 ms でした。

Emacs 内で動かす場合は、実験的な[モジュール用コンパイラ](bench/emacs/README.md)もあります。
`make emacs-module` でビルドできます。バッファ操作やマクロの一部を扱い、
混在モードでは未対応の式を Emacs が評価します。リンク先に Emacs 31.1.90 の
ソース全件の処理結果と、標準のネイティブコンパイラとの速度比較を掲載しています。

コンパイラは呼び出し元から引数の型と値の範囲を推論します。途中の計算もすべて
符号付き64ビット整数に収まると分かれば、型付き Lispect と同じ整数演算を使います。
範囲を超える可能性がある場合は、多倍長整数を扱える処理を残します。
[SBCL・Emacs・型付き Lispect との比較](bench/dialects/README.md)では、
二乗和、再帰、リスト処理を計測しています。

## 配布版 v0.13.0 を使ってみる

[Lispect 0.13.0 のダウンロード](https://github.com/askdkc/lispect/releases/tag/v0.13.0)では、
macOS ARM64、Windows x86_64、Linux x86_64 の各バイナリと SHA-256 チェックサムを配布しています。
Windows と Linux での実行に必要なツールは[配布版のガイド](docs/binaries.md)を参照してください。

macOS 13 以降の Apple シリコン搭載 Mac では、次の手順でダウンロードして検証できます。
macOS 版の標準アーカイブには CLICKEYS Inc.（チーム ID `A5ADGHS2V7`）の Developer ID で
署名した CLI が入っています。このリリースは Apple の公証を受けていません。

```sh
curl -fLO https://github.com/askdkc/lispect/releases/download/v0.13.0/lispect-0.13.0-macos-arm64.tar.gz
curl -fLO https://github.com/askdkc/lispect/releases/download/v0.13.0/lispect-0.13.0-macos-arm64.tar.gz.sha256
shasum -a 256 -c lispect-0.13.0-macos-arm64.tar.gz.sha256
tar -xzf lispect-0.13.0-macos-arm64.tar.gz
cd lispect-0.13.0-macos-arm64
codesign --verify --strict ./lispect
./install.sh
export PATH="$HOME/.local/bin:$PATH"
lispect eval '(+ 20 22)'
```

`42` と表示されます。同梱のソースコードからコンパイラ自身をビルドすることもできます。
別途コンパイラや開発ツールをインストールする必要はありません。

```sh
./lispect build compiler/lispect.lisp -o second
./second build compiler/lispect.lisp -o third
cmp second third
```

`cmp` が何も表示せずに終了すれば、2 世代のバイナリは 1 バイト単位で一致しています。

### 同じバグが再発したらビルドを止める

パーセント値を 0〜100 に収める関数で、範囲内の値まで 0 にしてしまうバグを AI が直したとします。
次のコードを、展開したディレクトリに `percent.lisp` という名前で保存します。

```lisp
(defun percent ((x i64)) i64
  (ensures (and (<= 0 result) (<= result 100)))
  (cond ((< x 0) 0)
        ((> x 100) 100)
        (else x)))

(defthm keep-valid-percentages ((x i64))
  (requires (and (<= 0 x) (<= x 100)))
  (= (percent x) x))

(print (percent (arg-int-or 0 42)))
```

証明には Z3 が必要です。未導入なら Homebrew の `brew install z3` でインストールできます。
検証付きでビルドして、できあがった実行ファイルを試します。

```sh
./lispect build --verified percent.lisp -o percent
./percent 140
./percent 37
```

順に `100`、`37` と表示されます。ここで `(else x)` を `(else 0)` に変え、
`./lispect verify percent.lisp` を実行すると、次のような反例が得られます。

```text
lispect: E_PROOF: keep-valid-percentages: theorem (counterexample to obligation: x=37)
```

0 は範囲内なので、`ensures` の条件は満たしています。それでも再発を検出できるのは、
**範囲内の値はすべてそのまま返す**という定理を `defthm` で書いておいたからです。
この状態では検証付きビルドが失敗します。`(else x)` に戻すと再び通ります。

### 対話モード

`./lispect repl` で式を試せます。対話モードでは型を推論できるので、
`(defun square (x) (* x x))` と定義して `(square 6)` を入力すると `36` が返ります。
終了するには `:quit` を入力します。

## Apple シリコンで MLX を使う（オプション）

Lispect から MLX でテンソル演算を実行できます。SafeTensors 形式の重みの読み込み、
JPEG 画像の切り抜きやサイズ変更、JSON の読み込みにも対応しています。
v0.13.0 の配布版には、MLX 用のビルドスクリプト、ランタイムのヘッダー、
[画像処理のテスト](tests/vision.lisp)が含まれています。

テストのビルドには Clang、Z3、MLX（ヘッダー、ネイティブライブラリ、Metal シェーダーを含む）、
json-c、jpeg-turbo が必要です。配布版を展開したディレクトリで、`photo.jpg` を手元の JPEG 画像の
パスに置き換えて次のコマンドを実行します。ソースコードからビルドする場合は、先にリポジトリの
ルートで `make mlx` を実行してください。テストが成功すると `OK` と表示されます。

```sh
tools/lispect-mlx check tests/vision.lisp
tools/lispect-mlx build tests/vision.lisp -o vision
./vision photo.jpg tests/vision.json
```

実行時には MLX とその Metal シェーダーが必要です。Python や Lispect は不要です。
コンパイラは引数の個数と Lispect の型をチェックします。ネイティブライブラリの呼び出しや
GPU の動作は証明の対象外です。ライブラリのパスの設定方法や利用できる演算については
[MLX ガイド](docs/mlx.md)を参照してください。

## Lispect の仕組み

1. **コードを調べる。** `./lispect --json check percent.lisp` で、プログラムを実行せずに名前、型、関数の呼び出しを確認します。
2. **ルールが守られることを証明する。** Lispect は条件分岐を記号的にたどり、許された入力の中に契約、ループ不変条件、定理を破るものがあるかを Z3 に問い合わせます。`./lispect --json verify percent.lisp` を使うと、AI はエラーの位置と、見つかった場合は反例を JSON で受け取れます。
3. **ネイティブ実行ファイルを作る。** `build --verified` は証明に成功したときだけビルドを進めます。Mac 版は標準で ARM64 の機械語を直接生成します。`--c` を指定すると Clang で最適化できます。`--jobs 4` などで並列実行を指定した場合も Clang を使います。完成したプログラムの実行に Lispect や Z3 は不要です。

## 設計哲学

**修正の理由をリポジトリに残す。** `37` を使ったテストは、実際に起きた不具合を一つ記録します。
0〜100 のすべての整数について定理を書けば、レビューした人が意図した振る舞いまで残せます。
検証付きビルドを CI に組み込めば、どの AI が変更しても同じ条件で検証できます。

**修正内容と同じくらい、ルールも丁寧にレビューする。** 先ほどの例では、`(percent 140)` が `0` を返しても検証は通ります。
100 を超えたら必ず 100 を返してほしいなら、その条件も書きます。
証明が及ぶのは、明記した性質と検証器が扱える安全性の範囲です。
条件を緩めれば、ビルドが保証する内容も変わります。

[言語仕様](docs/language.md) · [証明の仕組みと限界](docs/verification.md) · [ネイティブコンパイラ](docs/arm64.md) · [サンプル](examples/)

## ベンチマーク

### リポジトリ内のファイルを使った文字列処理

macOS 27.3.1 の ARM64 環境で、変更前（`7093b5a`）と変更後のコンパイラを使って
同じプログラムを `--arm64` でビルドしました。各実行ファイルを1回ずつ予備実行し、
その後5回ずつ交互に実行した時間の中央値です。入出力を含みます。すべての出力が
Python の標準ライブラリで生成した結果とバイト単位で一致しました。

| 処理 | 変更前 | 変更後 | 高速化率 |
| --- | ---: | ---: | ---: |
| [コンパイラのソースを HTML 用にエスケープ](bench/native/escape-html.lisp)（468,855 バイト） | 3,442.11 ms | 4.20 ms | 819 倍 |
| [ANSI テスト結果を JSON 文字列に変換](bench/native/escape-json.lisp)（711,217 バイト） | 8,573.11 ms | 6.48 ms | 1,322 倍 |

従来はループのたびに、それまでの出力全体をコピーしていました。
[新しい最適化](docs/arm64.md#text-processing)では出力サイズを先に計算し、一度に確保した領域に書き込みます。
高速化率は入力サイズやループの書き方によって変わります。[計測結果](bench/native/text-results.json)と[再現手順](docs/validation.md#runtime-regression-measurement)を掲載しています。

### ARM64 直接生成と手書きの C の比較

Apple M6、macOS 27.2.1 で、現在のソース版と手書きの C を CPU 1 スレッドで比較しました。
Lispect は `--arm64` で機械語を直接生成し、C は Apple Clang 21 の
`-O3 -march=native` でコンパイルしました。

| 処理 | Lispect | C | C の時間 ÷ Lispect の時間 |
| --- | ---: | ---: | ---: |
| 1 億個の整数のチェックサム | 7.195 ms | 14.097 ms | 1.96 倍 |
| 256³ の体積計算（どちらのソースも全ボクセルを走査） | 1.762 ms | 12.913 ms | 7.33 倍 |
| 再帰による Fibonacci(32) | 1.792 ms | 4.577 ms | 2.55 倍 |
| 512³ の体積計算（C も列単位に最適化、1 モデルあたり） | 0.122 ms | 0.178 ms | 1.46 倍 |

体積計算の速度差には、計算方法の違いが影響します。Lispect は全ボクセルの走査を
[列単位の計算に変換しても結果が変わらないことを Z3 で確認](docs/intervals.md)します。
最終行では、C 側もあらかじめ列単位の計算に最適化しました。
Fibonacci はどちらのソースも再帰呼び出しを 2 回行いますが、Lispect はこの形の漸化式を認識し、
連続する 2 項をまとめて計算します。

各 1 回のウォームアップ後、実行順を交互に入れ替えて 21 回測定した中央値です。
起動と出力にかかる時間を含み、コンパイルと証明の時間は除きました。
最終行は 1 プロセスで 256 件を処理し、合計時間を件数で割った値です。
[今回のプログラム](bench/native/)と入力では、全試行で出力が一致しました。

[測定結果](bench/native/results.json)を再現するには、Python 3、Clang、Z3 にパスを通し、
リポジトリのルートで次のコマンドを実行してください。結果は `target/native-results.json` に保存されます。

```sh
make bootstrap
python3 bench/native/run.py
```

### 旧バージョンと他言語の比較

[チェックサムのベンチマーク](bench/bench.py)では、1 億個の整数に同じビット演算を施して合計を出力します。
すべての実装で結果は `214747980183327845` と一致しました。
Lispect のコンパイル方式だけを変えて、2 回比較しました。
1 スレッド版は 1 回目に ARM64 の直接生成、2 回目に Clang を使いました。4 スレッド版はどちらも Clang を使います。

| 実装 | スレッド数 | 1 回目・標準 | 2 回目・`--c` |
| --- | ---: | ---: | ---: |
| Lispect 0.9.0 | 1 | 811.146 ms | 16.500 ms |
| Common Lisp（SBCL 2.6.11、型指定あり、事前コンパイル） | 1 | 43.224 ms | 41.089 ms |
| Python（CPython 3.9.6） | 1 | 7,475.764 ms | 7,055.964 ms |
| Lispect 0.9.0 `--jobs 4` | 最大 4 | 6.871 ms | 7.548 ms |

この表は 0.9.0 での測定結果です。現在のソースからビルドすると、
[ARM64 の直接生成](docs/arm64.md#numeric-optimization-in-the-direct-encoder)で
このループに NEON のベクトル命令を使います。従来の命令生成と比較するには `--arm64-reference` を指定してください。

測定環境は Apple M6、macOS 27.2.1、Apple Clang 21 です。1 回のウォームアップ後、
毎回新しいプロセスを起動して 7 回測定した中央値です。起動と出力にかかる時間を含み、コンパイルと証明の時間は除いています。

### コンパイラの自己ビルド

[自己コンパイルのベンチマーク](bench/arm64.py)では、同じ Mac で v0.9.0 のバイナリとソースコードを使い、
2 つの方式を 1 組として 6 回測定しました。中央値は ARM64 の直接生成で **8.708 ms**、
C 経由で Clang を使うと **7,940.565 ms** でした。
約 912 倍という差は、コンパイラの起動からビルド完了までの時間を比較したものです。
各方式で行うチェックの違いも含みます。

### 3D モデルの体積計算

[Lispect 0.7 での測定](bench/solid/README.md)では、コンパイラが 512³ 個のボクセルを走査する処理を、
列ごとに個数を求める処理に自動変換しました。1 モデルあたりの計算時間は、
最大 4 スレッドの Lispect で **0.0947 ms**、同じ計算法を手作業で最適化した 4 スレッドの C++ で **0.0867 ms** でした。
Apple M6 で実行順を入れ替えながら 15 回測定した中央値で、プロセスの起動時間は除いています。

[MIT ライセンス](LICENSE) © 2026 dkc
