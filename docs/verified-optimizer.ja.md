# 検証付き最適化の使い方

追加の規則は個別に試せます。通常のビルドは外部モデルや実行時間の探索を
起動しません。変換の正しさ、実行先、性能の採否を分けて記録します。

## P1　変換の記録

```sh
make arm64
work=$(mktemp -d)
lp=target/arm64/lispect
"$lp" emit-c --opt-report "$work/decision.json" bench/solid/volume.lisp > "$work/observed.c"
"$lp" emit-c bench/solid/volume.lisp > "$work/plain.c"
cmp "$work/plain.c" "$work/observed.c"
```

`--opt-report` は新しいファイルを要求します。各領域の `matched` は認識、
`authorized` は許可、`emitted` は生成、`selected` は選択された実装を示します。
実行を観測していない場合は `executed` が `unknown` です。
通常のCPU向け候補で証明が不成立、タイムアウト、応答不正の場合は元の計算を
保ちます。明示的な変換要求や生成後の不一致には従来の診断を返します。

## P2　区間と窓

```sh
src=bench/solid/two-holes.lisp
rule=interval.two-exclusions
"$lp" emit-proof --opt-in "$rule" "$src" > "$work/two.smt2"
z3 "$work/two.smt2"
"$lp" build --arm64 --opt-in "$rule" --opt-report "$work/two.json" "$src" -o "$work/two"
"$work/two" 7 55 13
"$lp" build --arm64 --no-interval "$src" -o "$work/scan"
"$lp" build --c --jobs 4 --opt-in "$rule" "$src" -o "$work/parallel"
```

* `interval.two-exclusions` は同じ中心を統合してから最大6群、除外2群を扱います。
  列ごとに有効な二つの閉区間を引き、共通部分を一度戻します。
  例の答えは549,950です。重複44点を補正しないと549,906になります。
  元の述語を基にした9課題すべてで、前提の充足と反例の不在を確認します。
* `window.residual` は符号付き整数の走査範囲を狭め、残余条件を保持します。
  幅が正であることなどの前提を満たさない入力では元の経路を実行します。
  連続する文書とIDの再登場を含む355,062条件、28,660,230位置を順序込みで照合しました。
* `interval.axis-cache` はARM64で全域の軸依存式を呼び出しごとに共有します。
  最大512要素です。表の作成も計測に含めます。

`--opt-in` と `--disable-rule` は規則ごとに指定できます。同じ規則への矛盾した
指定はエラーです。`--no-interval` と区間規則の明示的な有効化も併用できません。

## P3　算術・寿命・直接生成

* `series.quadratic` の実験版は積の前に約分し、幅1〜2³¹−1の非空区間で使います。
  範囲外は従来の計画に戻ります。従来の定数時間版との差は小さく、既定化を見送りました。
* `bytes.table` は各入力バイトの置換と最大出力長を検査します。
  入力文字列を保持したままGCを通す場合も照合します。
* `copy.last-use` は検査済みSSAの独立した4・8バイトのスタック領域に限定します。
  コピー元の後続利用、範囲の重なり、不明な参照ではコピーを残します。
* `arm64.register-forward`、`arm64.conditional-update`、`arm64.loop-latch` は
  それぞれ隣接するスカラー値の受け渡し、条件付き更新、ループ末尾の配置を扱います。
  同一の整数値に対する二点の等値判定は、差が2のべき乗で適切な即値を
  構成できる場合に限ります。生成命令から一致する二点を復元して検査します。

```sh
make target/arm64/lispect-unit
unit=target/arm64/lispect-unit
"$lp" compile bench/native/conditional.c --no-clang --emit-ir -o "$work/input.lir"
"$unit" --unit "$work/input.lir" "$work/result.o" --opt-report "$work/result.json" \
  --opt-in arm64.register-forward --opt-in arm64.conditional-update --opt-in arm64.loop-latch
python3 -B bench/native/verified-paths.py "$lp" --unit "$unit" --rounds 24
python3 -B bench/native/c-family.py --cli "$lp" --unit "$unit" --rounds 24
python3 -B bench/native/closed-ownership.py --cli "$lp" --unit "$unit" --rounds 24
```

単一ソースの `--no-clang` は対応するC系の構文から直接生成します。
閉じたリンク単位の実験では、プロバイダー・利用側・エントリーを一度に指定し、
シンボルの同一性を確認します。C/C++の計測ドライバーにはClangを、
SwiftとObjective-CにはAppleのフロントエンドと補助コードを使います。
参照カウント、弱参照、解放時の効果、エラー経路を含む検査は
[所有権の試験](../tests/closed-ownership.py)で確認できます。

## P4・P5　オフライン探索と提案の再生

```sh
tools/lispect-autotune bench/solid/two-holes.lisp --compiler "$lp" \
  --inputs bench/native/tuning/solid.json --cache "$work/cache" --rounds 24
python3 -B tests/optimizer-selection.py
python3 -B tests/optimizer-proposals.py "$lp"
```

探索、閾値調整、評価に別々の入力を使います。性能キャッシュは候補の
判断材料に限り、コンパイラで毎回適用条件を検査します。`--proposals` は
許可された規則と型に限ったローカルのJSONを受け取ります。
固定応答による再生と拒否試験を実施しました。外部モデルによる新規規則の
発見は未評価です。評価した3入力群では最良の固定方式を安定して上回れず、
自動選択は既定で無効です。

## P6　Attention

既存マスクを保持する経路と、明示的な `mx-window-sdpa-f32` を分けます。
文書IDが再登場する場合も窓内のID比較を保持します。後者は有限入力の
自己Attention向けで、MLXの積和またはMetalを指定して同期・読み戻しまで測ります。
高精度参照に対して62条件、各834,752要素で許容誤差超過は0件でした。
既存の高速SDPAは一部のf32入力で同じ誤差条件を満たさず、この経路を
自動置換していません。CUDA、学習、分散実行への外挿はしていません。

実行には [MLXの準備](mlx.md) が必要です。

```sh
make mlx
tools/lispect-mlx check tests/attention.lisp
tools/lispect-mlx build tests/attention.lisp -o "$work/attention"
"$work/attention"
python3 -B bench/native/attention.py "$work/attention" --precise
```

[アプリの実測値](application-performance.ja.md) ・ [Groongaの再計測](../ports/groonga-16.1.8/README.md) ・ [simdjsonの比較条件](../ports/simdjson-3.13.0/README.md)
