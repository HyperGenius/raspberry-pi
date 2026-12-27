# 記事の要約（roles/article_summary）

導入・API キーの更新・確認の手順は [guide/rss.md](../guide/rss.md#記事の要約article-summary)。

🤔 を付けた記事の全文を取得し、LLM（Claude の API）で日本語の短い要約（内容・要点・読者）を作る。要約は FreshRSS の拡張が記事の先頭に表示する。`freshrss` グループのホストに適用する。**記事の本文を外部の API に送る。**

| 構成 | 内容 |
|---|---|
| `/opt/article-summary/build/` | イメージのビルドに使うファイル |
| `/etc/article-summary/api-key` | Claude の API キー（`root` の `0600`）。標準入力でコンテナに渡す |
| `/etc/systemd/system/article-summary.{service,timer}` | 毎日の実行 |
| `/usr/local/libexec/article-summary-metrics` | 実行の結果とキーの期限を、下のメトリクスに書く（`ExecStopPost`。失敗・タイムアウトでも動く） |
| `/run/compose-metrics/article_summary.prom` | メトリクス（Alloy の textfile コレクタが読む。tmpfs） |
| `rss-embedding` の DB（`rss.sqlite`）の `summaries`・`api_usage` | 要約（作れなかった理由を含む）と、API の利用額 |
| `/var/lib/article-summaries/<記事の ID>.json` | 拡張が読むファイル。DB から作り直せる |

| 変数 | 既定 | 内容 |
|---|---|---|
| `article_summary_api_key_expires_on` | `""` | API キーの期限（`"2027-01-26"` の形。`host_vars` に書く）。7 日前から Slack に通知する。期限のないキーなら空にする |
| `article_summary_model` | `claude-haiku-5-5` | モデル |
| `article_summary_input_price` / `article_summary_output_price` | `0.10` / `0.50` | 100 万トークンあたりの[料金](https://platform.claude.com/docs/en/about-claude/pricing)（USD）。**モデルを変えたら必ず一緒に直す** |
| `article_summary_monthly_budget_usd` | `2.5` | 月（UTC）の利用額の上限（USD、税抜き） |
| `article_summary_max_articles` | `30` | 1 回に処理する記事の数の上限 |
| `article_summary_feed_min_chars` | `1000` | フィードの本文がこれ以上長ければ、全文を取得せずに使う |
| `article_summary_max_chars` | `30000` | LLM に渡す本文の長さの上限。超えた分は切り、要約に「途中まで」と表示する |
| `article_summary_schedule` | `*-*-* 05:50:00` | 実行する時刻。ラベルを取り込む `rss-embedding`（05:20）の後にする |

- 対象は、🤔 が付いていて、👍 / 👎 がまだなく、要約もない記事だけ。一度作った要約は作り直さない
- 費用は、リクエストの前に「今月の利用額 + 今回の最大の額」が上限を超えないことを確かめ、超えるなら止める。応答を受け取れなかったリクエストは、最大の額で数える。料金の設定に基づく計算なので、**Claude Console でもクレジットの自動追加を無効にしておく**
- 取得は robots.txt に従い、同じサイトには 5 秒以上空ける。LAN 内などの公開でないアドレスには接続しない（リダイレクト先も確かめる）。取得した全文は保存しない
- 本文を取れなかった記事（有料、取得の拒否、PDF など）は、タイトルから推測せず「要約なし」と理由を表示する。一時的な失敗は 3 回まで試す
- 記事の本文は信頼できない入力として扱う。LLM にはツールを持たせず、出力の形式を固定し、表示するときにエスケープする
- 実行のたびに、最初に API キーが使えるかをモデルの情報の API（課金されない）で確かめる。対象の記事が 0 件の日も、期限切れに気づける
- 要約は画面でだけ差し込み、API では返さない（`rss-embedding` が取り込む本文に混ざらないようにするため）
