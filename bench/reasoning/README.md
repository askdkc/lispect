# 情報不足の検出と出典照合の実験

## 何を測ったか

従来の `lispect reasoning` は、証明できない外部事実も、社内の予定など
検索すべきでない情報も `unknown` として扱う。試作では、エージェントが
公開情報を `(fact "対象" "項目" "主張値")` として渡す。値がまだない場合は
`(fact "対象" "項目" unknown)` と書ける。

Lispect は対象と項目の組で照合し、資料がない場合と資料同士が食い違う場合に
`web_search` を返す。主張値を検索語に加えないので、正しい値と誤った値から
同じ検索語ができる。非公開情報や質問の条件不足には `unknown` を使い、
検索語を含まない `needs_context` を返す。[入出力例](../../docs/reasoning.md#detect-missing-information)

## 再現手順

リポジトリのルートで実行する。ACL2 と timeout が必要。
旧版との比較には、変更前の bdcaf87 からビルドした実行ファイルを
`--baseline /path/to/lispect` で指定できる。

```sh
make bootstrap
python3 bench/reasoning/check.py
python3 bench/reasoning/check.py --live
```

通常実行は固定値を使った回帰試験。`--live` では、この Mac の
`~/.local/bin/firecrawl-local` に公開情報の検索語6件を渡す。
各検索で URL が返ったかと、上位5件に指定した公式 URL があるかを別々に数える。
1件でも検索結果が空または検索不能なら、照合の結果を表示した後に終了コード1を返す。
検索の成否と照合の精度を
分けて測るため、次に既知の公式 URL を直接取得する。Python はリリース名と
公開日、RFC は文書番号と題名または発行年月をページから抽出する。
検索結果の要約は証拠に使わない。対象ページの取り違え、転送先の相違、
抽出の失敗があれば試験は失敗する。正解値で補完しない。

## 今回の実測

2026-12-21 に bdcaf87 を基点とした試作版と ACL2 で実行した。
各項目に正しい値と誤った値を1件ずつ与えた。12件は6項目の対であり、
独立した12種類の問題ではない。

| 段階 | 観測結果 |
| --- | --- |
| 従来版 | 公開情報12件と非公開情報2件はすべて `unknown` |
| 試作版、資料なし | 公開情報12件で検索を提案。重複を除くと6件 |
| 対照群 | 非公開情報2件、計算の正誤2件、逆の推論1件、未対応式1件で検索提案0件 |
| ローカル検索、修正前 | 検索結果あり0/6、指定 URL の発見0/6 |
| ローカル検索、修正後 | 検索結果あり6/6、指定 URL の発見5/6。全件で発行元のページが上位5件に入った |
| 既知の公式 URL の直接取得 | 6/6。値の一致6件、不一致6件。誤った値の見逃し0件 |
| 観測値への機械的置換後 | 一致12件。形式証明済みに昇格した外部事実は0件 |

実測の対象は [Python 3.11.0](https://www.python.org/downloads/release/python-3110/)、
[3.12.0](https://www.python.org/downloads/release/python-3120/)、
[3.13.0](https://www.python.org/downloads/release/python-3130/) の公開日、
[RFC 9110](https://www.rfc-editor.org/info/rfc9110/) と
[RFC 8446](https://www.rfc-editor.org/info/rfc8446/) の題名、
[RFC 8259](https://www.rfc-editor.org/info/rfc8259/) の発行年月。

### ローカル検索の復旧

この Mac の Firecrawl は SearXNG に問い合わせる。修正前は DuckDuckGo が
3秒でタイムアウトし、Google CSE がリクエスト制限を返した。SearXNG は
HTTP 200 でも `results` が空で、`unresponsive_engines` に両方のエラーがあった。
Firecrawl の DuckDuckGo への再試行もタイムアウトした。サービスの起動状態や
API の `success` だけではこの障害を検出できない。

同じネットワークで Yahoo が英語・日本語の両方に応答することを確かめ、
専用の Compose 設定から生成される SearXNG の `settings.yml` に次の設定を追加した。
この設定はローカル環境のもので、Lispect のインストールでは変更しない。

```yaml
engines:
  - name: yahoo
    disabled: false
    timeout: 8.0
  - name: duckduckgo
    disabled: true
  - name: google cse
    disabled: true
```

再測定では CLI と MCP の両方で各検索に5件ずつ返った。
`RFC 9110 title` は一覧の指定 URL に代わり[発行元の本文](https://www.rfc-editor.org/rfc/rfc9110.html)が
先頭だった。別途 `site:rfc-editor.org/info RFC 9110 title` で指定 URL も確認した。
この追加検索は5/6の集計に含めていない。検索順位は時期や環境によって変わる。

別に日本語の例を1件、エージェントが手動で処理した。
「はやぶさ2 カプセル 地球帰還日 日本時間」という検索語を受け取り、
初回はローカル検索が空だったため別の Web 検索で JAXA の資料を見つけた。
修正後は同じ検索語で[JAXA の特集](https://www.isas.jaxa.jp/feature/special_issues/haya2/)が
ローカル検索の2件目に入った。
ローカル Firecrawl で[再突入の撮影記録](https://www.hayabusa2.jaxa.jp/en/topics/20201206_fireball/)と
[回収報告](https://www.isas.jaxa.jp/en/topics/002515.html)を取得した。
日本時間で2020年12月5日とした初稿は不一致となり、再突入を12月6日とした改稿は一致した。
項目の選択と資料の読み取りはエージェントが担当した。

## 判定の限界と次の検証

- AI が自由文から前提を全て拾えるか、公開可能かを識別できるかは未測定。
  既知の資料から抽出した値への置換は、AI の回答精度の測定には使えない。
- 文字列を比較するので、同じ日付でも「2023年10月2日」と「2023-10-02」は不一致になった。
  比較前に表記、単位、版、時点をそろえる必要がある。
- 架空の観測値を記入すると、同じ値の主張にも `source_match` が出た。
  URL の実在性や資料の信用性を保証しない。照合結果は `proved` と分離し、
  `ok: false` と終了コード1を維持する。
- 次は出典 URL を伏せた未使用の質問を用意し、検索による一次資料の発見率と、
  第三者が採点した改稿前後の正答率を別々に測る。今回の結果からは、
  汎用の自動検索や法解釈の正しさまでは判断できない。
