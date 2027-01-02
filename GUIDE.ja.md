# Lispect

[English](GUIDE.md) · 日本語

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

## x86_64 Windows 版

Apple シリコン搭載 Mac で `brew install zig` のあとに `make windows-kit` を実行すると、
`target/windows/Lispect-Windows-x86_64.zip` ができます。
Windows で展開すると、PowerShell から `.\lispect.exe check .\closures.lisp` で
型検査できます。`eval`、`run`、`build` には Windows 版 Zig が、`verify` と
検証付きビルドには Z3 が必要です。詳しくは [Windows 版の使い方](docs/windows.md)を参照してください。

同梱の `.\Rosetta.exe .\closures.arm64` は Zig や Python を使わずに `42` を表示します。
外部プロセスも起動できるため、信頼できる Lispect の実行ファイルだけを渡してください。

## x86_64 Linux 版

Linux では Python 3.9 以降、Make、Clang、静的リンク用の libc 開発ファイルを用意します。
リポジトリに同梱したコンパイラを使うので、Mac は不要です。

```sh
make linux-x86_64
tools/lispect run examples/closures.lisp
```

実行すると `42` と表示されます。Mac でも `brew install zig` のあとに
`make linux-x86_64` を実行すると、Linux 用の `target/x86_64/lispect` が生成されます。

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

## 代数的データ型と網羅性検査

`defdata` で型とコンストラクタを宣言します。`match` は値を一度だけ評価し、
コンストラクタごとに分岐します。次の例は `42` を出力します。

```lisp
(defdata expr (literal i64) (sum expr expr))
(defun evaluate ((e expr)) i64
  (match e
    ((literal n) n)
    ((sum x y) (+ (evaluate x) (evaluate y)))))
(print (evaluate (sum (literal 40) (literal 2))))
```

型に `(neg expr)` を追加して分岐を増やし忘れると、`check` で
`E_MATCH: missing case neg` が出ます。重複した分岐やフィールドの型の誤りも検出します。
使わないフィールドには `_` を書けます。すべてのコンストラクタが引数を持たない型は
整数だけで表現し、値の生成にヒープを使いません。フィールドを持つ型は GC の管理対象です。

```sh
tools/lispect run examples/data.lisp
tools/lispect --json describe examples/data.lisp
tools/lispect translate --infer examples/data.lisp
```

[構文木の例](examples/data.lisp)と[型の仕様](docs/language.md#closed-algebraic-data-types)を参照してください。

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

## Apple Silicon で Emacs をビルドする

Apple Silicon 用のスタンドアロン配布物と、対応する GNU Emacs 31.1.90 のソースを使います。信頼できるソースの最上位で実行してください。

```sh
lispect compile . --plan
lispect compile .
open "../Lispect Emacs.app"
```

既定の出力先はソースの隣の `Lispect Emacs.app` です。作業先にはソースのディレクトリ名に `-lispect-build` を加えた名前を使います。既存のアプリは上書きしません。

外付けドライブに作業ファイルとアプリを置く場合は、初回から両方のパスを指定します。`EXTERNAL-DRIVE` は実際のボリューム名に置き換えてください。

```sh
lispect compile . --work "/Volumes/EXTERNAL-DRIVE/emacs-work" -o "/Volumes/EXTERNAL-DRIVE/Lispect Emacs.app"
```

既存の Emacs、Clang、LLVM の開発ツール、Python、Make、Autoconf、Texinfo は不要です。macOS 標準のシェル、フレームワーク、`codesign` を使います。配布物の `emacs-libs/` には GMP、GnuTLS、Tree-sitter、libgccjit など、この構成が使う共有ライブラリが入ります。Lispect が配布対象の ELN を直接生成します。開発用チェックアウトに `emacs-libs/` がない場合は `ports/emacs-31.1.90/libraries` に記載したローカルライブラリを参照します。

[変換と再開の手順](docs/emacs-macos.ja.md) · [比較用ベンチマーク](bench/emacs/core/README.md)

## Lispect で S 式を書き換える

`match-node` は入力を一度だけ評価し、形と型が一致した最初の節を実行します。
次の例では、`(? x node)` が左辺を受け取り、準クォートで新しい式を作ります。

```lisp
(defun simplify ((expr node)) node
  (match-node expr
    ((mul i64 (? x node) 8) `(shl i64 ,x ,(sexp i64 3)))
    (else expr)))
```

`(sexp i64 3)` は整数からノードを作ります。`i64`、`bool`、`str`、`node` を
構築とパターンの両方で指定できます。`defmacro` の引数の末尾に `&rest clauses` と書くと、
残りの引数をまとめて受け取り、`,@clauses` で規則を並べられます。

```sh
tools/lispect run examples/ir-rewrite.lisp
tools/lispect translate --infer examples/ir-rewrite.lisp
make test-ir-rewrite
```

[実際の共通 IR の規則](compiler/ir-rewrite.lisp)は、結果の型が `i64` で演算フラグのない乗算だけを対象にします。
`target/arm64/lispect-unit --rewrite` は標準入力からネイティブモジュールの S 式を読み、
書き換え後に検査して LLVM IR を出力します。簡易 ARM64 生成器でも同じ規則を適用します。通常の LLVM 経由の取り込みでは適用しません。
[構文と使い方](docs/language.md#constructing-and-matching-s-expressions)も参照してください。

### defrewrite で意味保存を検証する

```lisp
(defrewrite add-zero (add i64 ?x 0) ?x)
(defrewrite mul-eight (mul i64 ?x 8) (shl i64 ?x 3))

(let ((tree `(add i64 (mul i64 input 8) 0)))
  (print (match-node (mul-eight (add-zero tree))
           ((shl i64 input 3) true)
           (else false))))
```

規則名は関数名になります。呼び出すと根の式を一度照合し、一致しなければ元のノードを返します。
複数の規則を使うときは上の例のように適用順を指定します。

コンパイル時に Z3 がすべての 64 ビット整数について左右の値が一致するか調べます。
`check` だけでも未使用の規則を含めて検証します。例えばシフト量を 3 から 2 に変えると、
`E_PROOF` と反例が表示されます。証明が完了しない場合もビルドは止まります。
規則を含むソースのコンパイル時には `z3` を PATH に置いてください。

対象は副作用のない `i64` の値を表す式です。シフト量は 0〜63 の整数リテラルに限ります。
任意の関数呼び出しやメモリ操作の意味保存は検証対象外です。
[規則の文法と対応演算](docs/language.md#verified-rewrite-rules)も参照してください。

macOS の C・Objective-C・C++ は、既定で Emacs と同じ ARM64 直接生成器を使います。
対応するソースは Lispect が直接型付き S 式に変換し、所有権と境界を検査します。互換経路では Clang の LLVM IR を取り込みます。
対応する整数演算では Lispect 本体と同じ式グラフ、レジスタ割り当て、命令選択を使い、
条件を満たす等差数列ループは `fold` と同じ計算に置き換えます。
[共通化の範囲と制約](docs/native-ir.md#shared-native-optimization)を参照してください。

比較用の LLVM 経路は `tools/lispect compile table.c --llvm -o table` と指定できます。
単一ファイルの比較用経路では、共通 IR の検査後に LLVM で機械語を生成します。Emacs 本体の直接ビルドには不要です。
[Emacs の全翻訳単位を使う回帰テスト](docs/emacs-macos.ja.md#直接生成器の回帰テスト)
も用意しています。

## 共通 IR から ARM64 の機械語を直接生成する

Apple シリコン搭載 Mac で次の例を実行できます。最初のプログラムは
`scale(5)` が 40 を返すと終了コード 0 で終了します。

```sh
make test-native-ir
tools/lispect compile examples/arm64.lir -o target/scale-test
target/scale-test
tools/lispect compile examples/native-ir.ll --emit-ir -o target/compute.lir
target/arm64/lispect-unit --check-ir < target/compute.lir
tools/lispect compile target/compute.lir -c -o target/compute.o
```

`.lir` は型付き S 式の共通 IR、`.ll` は LLVM IR です。C・Objective-C・C++ 由来の
ファイル名が残る場合は、保存した IR からも Lispect が直接 Mach-O を生成します。
その他の IR では、小規模な整数演算や直接呼び出しに対応する生成器を使い、Python が
機械語をオブジェクトに格納します。未対応の処理があると既存の出力を残して停止します。
[共通 IR の形式と対応範囲](docs/native-ir.md)を参照してください。

## C と C++ を共通 IR 経由で ARM64 にコンパイルする

Apple シリコン搭載 Mac で Xcode Command Line Tools と Z3 を用意します。
テスト、保存済み IR の読み込み、比較用の `--llvm` には Python 3 も使います。
[Lispect のフロントエンド](compiler/ir-c-family.lisp)は、対応するソースの前処理、
構文解析、型検査、Darwin ARM64 の ABI 決定を行い、共通 IR を直接生成します。
`--no-clang` を選ぶと単一ファイルのリンクまで Lispect が行い、未対応の入力で停止します。
通常の単一ファイルでは、ソースの解析に失敗すると理由を表示して Clang の互換経路を試す場合があります。
`--no-clang-opt` は Clang の最適化を止める指定で、構文解析には Clang を使います。

```sh
tools/lispect compile examples/native-scalar.cpp --no-clang -o target/native-scalar
target/native-scalar
tools/lispect compile examples/native-message.m --no-clang -c -o target/message.o
```

C++ の例は二乗和を検査し、成功すると終了コード 0 を返します。
Objective-C の例は別途実装したオブジェクトにメッセージを送る関数です。
次の `native-cpp.cpp` は標準ライブラリを使うため、Clang の互換経路が必要です。

```sh
make test-c-family
tools/lispect compile examples/native-c.c --no-clang -o target/native-c
target/native-c a b
tools/lispect compile examples/native-cpp.cpp --arm64 -o target/native-cpp
target/native-cpp a b
```

出力は順に `argc=3 sum=3` と `square=9` です。次の例では共通 IR を保存し、
ソースファイルを読み直さずに Mach-O オブジェクトを作ります。

```sh
tools/lispect compile examples/native-cpp.cpp --emit-ir -o target/square.lir
target/arm64/lispect-unit --check-ir < target/square.lir
tools/lispect compile target/square.lir -c -o target/square.o
clang++ target/square.o -o target/square
```

`.c` の既定は C17、`.cpp`、`.cc`、`.cxx`、`.c++`、`.C` の既定は C++17 です。
`-std=c++20` などで規格を選べます。`-I` と `-D` は複数指定できます。
複数の翻訳単位がある場合は、それぞれ `-c` でコンパイルしてからリンクしてください。

互換経路では C++ でも Clang のベクトル化を有効にし、
対応する SIMD 命令、テンプレートの弱いシンボル、配列境界の実行時検査を生成します。
独自の優先順位を持つ初期化処理やスレッドローカル変数を受け取ると停止し、
既存の出力を残します。
[共通 IR と直接生成の仕様](docs/native-ir.md)も参照してください。

## macOS の Objective-C と Swift をコンパイルする（実験的機能）

Apple シリコン搭載 Mac で、Xcode Command Line Tools、Python 3、変換器のビルドに使う Z3 を用意します。
ソースツリーから試す場合は、下の `lispect` を `tools/lispect` に置き換えてください。

```sh
cat > hello.m <<'EOF'
#import <Foundation/Foundation.h>
int main(void) {
    @autoreleasepool { puts([@"hello" uppercaseString].UTF8String); }
    return 0;
}
EOF
lispect compile hello.m -o hello
./hello

printf '%s\n' 'import AppKit' 'print(NSStringFromClass(NSWindow.self))' > window.swift
lispect compile window.swift -framework AppKit -o window
./window
```

最初の例は `HELLO`、次の例は `NSWindow` を表示します。Objective-C では ARC を有効にし、
Foundation をリンクします。他のフレームワークは `-framework 名前` で追加できます。
`lispect compile hello.m -c -o hello.o` でリンク前の ARM64 オブジェクトを生成できます。

対象は単一ファイルです。上記の AppKit の例では、Clang または Swift が出力した LLVM IR を Lispect の型付きブロックに変換し、
Objective-C は Lispect が直接 ARM64 命令を生成します。Swift は既定で検査後の IR から Clang が機械語を生成します。
未対応の命令があると処理を中止し、
既存の出力を残します。ARC の所有権やプログラム全体の意味等価性は証明しません。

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

## 配布版で試す例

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
v0.17.0 の配布版には、MLX 用のビルドスクリプト、ランタイムのヘッダー、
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

[検証付き最適化の使い方](docs/verified-optimizer.ja.md)に、規則ごとの選択方法、
検査内容、外部モデルを使わない再現手順をまとめました。

[Emacs と Groonga の実行時間、C11・C++20 との比較](docs/application-performance.ja.md)は
リポジトリ外のソースツリーを必要とするため、v0.17.0 では再測定していません（履歴値として参照してください）。

「履歴」と明記した項目を除き、以下の表は **2027-01-02** に公開された **Lispect 0.17.0**
macOS ARM64 リリースバイナリ（`9cc7520`、SHA-256 `def0639a6ffeefbf289e5245e17429e53cec27a4c7ec99933363a79f52ba2e11`）を使い、
Apple M6 Mac mini（12 コア、32 GB RAM、AC 電源）、macOS 27.3.1、Apple Clang 21.0.0、Z3 5.4.1 で実測した値です。

### ARM64 直接生成と手書きの C の比較

Apple M6、macOS 27.3.1 で、Lispect 0.17.0（`9cc7520`）と手書きの C を CPU 1 スレッドで比較しました。
Lispect は `--arm64` で機械語を直接生成し、C は Apple Clang 21.0.0 の
`-O3 -march=native` でコンパイルしました。

| 処理 | Lispect 0.17.0 の中央値（最小〜最大）、ms | C の中央値（最小〜最大）、ms | C の時間 ÷ Lispect の時間 |
| --- | ---: | ---: | ---: |
| 1 億個の整数のチェックサム | 7.156（6.893〜9.428） | 13.843（13.555〜23.213） | 1.93 倍 |
| 256³ の体積計算（どちらのソースも全ボクセルを走査） | 1.793（1.466〜2.726） | 12.577（12.355〜20.771） | 7.02 倍 |
| 再帰による Fibonacci(32) | 1.719（1.458〜4.834） | 4.544（4.144〜12.361） | 2.64 倍 |
| 512³ の体積計算（C も列単位に最適化、1 モデルあたり） | 0.120（0.119〜0.128） | 0.174（0.173〜0.175） | 1.45 倍 |

あわせて実行した `--cxx`（C11・C++20 `-std=c++20 -O3 -march=native`・明示的 NEON の `mix-neon`）では、
Lispect 0.17.0 の中央値は `mix` 7.297 ms 対 C 13.954 ms / C++ 13.963 ms（1.91 倍）、
`volume` 1.970 ms 対 C 12.715 ms / C++ 13.064 ms（6.45 倍 / 6.63 倍）、
`fib` 1.728 ms 対 C 4.384 ms / C++ 4.358 ms（2.54 倍 / 2.52 倍）、
`batch` 0.121 ms 対 C 0.175 ms / C++ 0.175 ms（1.45 倍）、
`mix-neon` 7.346 ms 対 C 17.682 ms / C++ 17.745 ms（2.41 倍 / 2.42 倍）でした。

体積計算の速度差には、計算方法の違いが影響します。Lispect は全ボクセルの走査を
[列単位の計算に変換しても結果が変わらないことを Z3 で確認](docs/intervals.md)します。
最終行では、C 側もあらかじめ列単位の計算に最適化しました。
Fibonacci はどちらのソースも再帰呼び出しを 2 回行いますが、Lispect はこの形の漸化式を認識し、
連続する 2 項をまとめて計算します。

各 1 回のウォームアップ後、実行順を交互に入れ替え、毎回新しいプロセスで各実装を 21 回測定しました。
起動と出力にかかる時間を含み、コンパイルと証明の時間は除きました。
最終行は 1 プロセスで 16 種類のモデルを各 16 回処理し、合計時間を 256 で割った値です。
[今回のプログラム](bench/native/)と入力では、全試行で出力が一致しました。

測定結果を再現するには、Python 3、Clang、Z3 にパスを通し、
リポジトリのルートで次のコマンドを実行してください。結果は `target/native-results.json`
（`--cxx` 指定時は `target/native-cxx-results.json`）に保存されます。

```sh
make bootstrap
python3 bench/native/run.py
```

*履歴（Lispect 0.16.0、`771536b`、[bench/native/results.json](bench/native/results.json) に記録）:*
チェックサム 6.993 ms 対 C 13.545 ms（1.94 倍）、256³ 体積 1.720 ms 対 C 12.465 ms（7.25 倍）、
Fibonacci(32) 1.734 ms 対 C 4.336 ms（2.50 倍）、512³ 列単位最適化バッチ 0.117 ms 対 C 0.171 ms（1.47 倍）。

### 1 億個の整数のチェックサムを Lispect・SBCL・Python で比較

[チェックサムのベンチマーク](bench/bench.py)では、1 億個の整数に同じビット演算を施して合計を出力します。
全実装で、毎回の出力が `214747980183327845` と一致しました。

| 実装 | スレッド数 | 中央値（ms） | 最小〜最大（ms） |
| --- | ---: | ---: | ---: |
| Lispect 0.17.0（ARM64 直接生成） | 1 | 7.361 | 7.194〜7.501 |
| Lispect 0.17.0 `--c`（Clang） | 1 | 14.167 | 13.956〜14.293 |
| Lispect 0.17.0 `--jobs 4`（Clang） | 最大 4 | 5.885 | 5.672〜6.220 |
| Common Lisp（SBCL 2.7.0、型指定あり、事前コンパイル） | 1 | 44.965 | 43.820〜45.705 |
| Python（CPython 3.9.6） | 1 | 6,521.677 | 6,305.395〜6,637.413 |

Apple M6、macOS 27.3.1、Apple Clang 21.0.0、SBCL 2.7.0 で、公開済み Lispect 0.17.0 バイナリ（`9cc7520`）を使いました。
各実装を 1 回ずつウォームアップした後、実行順を入れ替えながら 7 回ずつ測定しました。
毎回新しいプロセスを起動し、起動と出力を含む時間を測りました。コンパイルと証明の時間は除いています。
同じ実行で、C `-O3` は 14.197 ms（13.874〜14.263）、自動ベクトル化なしの C `-O3` は 30.151 ms（25.632〜30.380）、
手書き NEON の C `-O3` は 17.823 ms（17.445〜18.170）でした。

SBCL を PATH に追加し、リポジトリのルートで次のコマンドを実行すると、同じ条件で比較できます。

```sh
make bootstrap
python3 bench/bench.py --iterations 100000000 --runs 7 --script-iterations 0 --compare-c
```

*履歴（Lispect 0.16.0、`771536b`、SBCL 2.6.11）:*
ARM64 直接生成 7.005 ms（6.865〜7.339）、`--c` 13.891 ms（13.511〜13.986）、
`--jobs 4` 5.821 ms（5.656〜5.981）、SBCL 2.6.11 40.840 ms（40.084〜41.425）、
CPython 3.9.6 6,251.525 ms（6,152.149〜6,386.730）。

### リポジトリ内のファイルを使った文字列処理

公開済み Lispect 0.17.0（`9cc7520`）で [bench/native/text.py](bench/native/text.py)（`--arm64`、
1 回の予備実行後 5 回測定、Python 標準ライブラリとバイト単位で一致確認）を実行したところ、
[コンパイラのソースを HTML 用にエスケープ](bench/native/escape-html.lisp)（v0.17.0 では 602,969 バイト）は
**3.67 ms** / **4.60 ms**（対称 2 系統の中央値）、
[ANSI テスト結果を JSON 文字列に変換](bench/native/escape-json.lisp)（711,217 バイト）は
**4.19 ms** / **3.87 ms** でした。

*履歴（変更前コミット `7093b5a` と変更後の比較、macOS 27.3.1 ARM64。基準コミットが古く、
当時の `compiler/lispect.lisp` は 468,855 バイトだったため v0.17.0 の絶対値とは直接比較不可）:*

| 処理（履歴、`7093b5a` 基準） | 変更前 | 変更後 | 高速化率 |
| --- | ---: | ---: | ---: |
| [コンパイラのソースを HTML 用にエスケープ](bench/native/escape-html.lisp)（468,855 バイト） | 3,442.11 ms | 4.20 ms | 819 倍 |
| [ANSI テスト結果を JSON 文字列に変換](bench/native/escape-json.lisp)（711,217 バイト） | 8,573.11 ms | 6.48 ms | 1,322 倍 |

従来はループのたびに、それまでの出力全体をコピーしていました。
[新しい最適化](docs/arm64.md#text-processing)では出力サイズを先に計算し、一度に確保した領域に書き込みます。
高速化率は入力サイズやループの書き方によって変わります。[履歴の計測結果](bench/native/text-results.json)と
[再現手順](docs/validation.md#runtime-regression-measurement)を掲載しています。

### コンパイラの自己ビルド

公開済み Lispect 0.17.0（`9cc7520`）のバイナリと v0.17.0 の `compiler/lispect.lisp`（602,969 バイト）で
[自己コンパイルのベンチマーク](bench/arm64.py)（2 方式を 1 組として 6 回測定）を実行したところ、
中央値は ARM64 の直接生成で **609.109 ms**（604.135〜612.418 ms）、
C 経由で Clang を使うと **9,938.613 ms**（9,907.757〜9,968.971 ms、**16.32 倍**）でした。
コンパイラの起動からビルド完了までの時間であり、各方式で行うチェックの違いも含みます。

*履歴（v0.9.0 のバイナリと当時の小規模なコンパイラソース）:*
中央値は ARM64 直接生成 **8.708 ms**、C 経由 Clang **7,940.565 ms**（約 912 倍）。

### 3D モデルの体積計算

公開済み Lispect 0.17.0（`9cc7520`）で [3D モデルの体積計算ベンチマーク](bench/solid/README.md)
（`make benchmark-metal`、Apple M6、15 回ローテーション測定、プロセス起動時間除外。
`bench.mm` は最小・中央値・最大の集計値のみ出力するため個別生値なし）を再測定したところ、
512³ モデルの 1 モデルあたり中央値は、自動変換した最大 4 スレッド CPU で **0.0945 ms**（0.0880〜0.1144 ms）、
ハードウェア平方根を使う手作業最適化 4 スレッド C++ で **0.0887 ms**（0.0829〜0.1017 ms）でした。
512³ モデル 16 種類のバッチ処理（10 回測定）では、自動 CPU が **0.0951 ms**/モデル、
最適化 C++ が **0.0891 ms**/モデル、自動 Metal GPU が **0.0358 ms**/モデルでした。全試行で結果が一致しました。

*履歴（Lispect 0.7）:* 512³ モデルの 1 モデルあたり中央値は最大 4 スレッド CPU で **0.0947 ms**、
手作業最適化 4 スレッド C++ で **0.0867 ms**。
[MIT ライセンス](LICENSE) © 2026 dkc
