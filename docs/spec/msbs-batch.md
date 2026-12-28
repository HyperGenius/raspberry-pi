# msbs-next の定期バトル（roles/msbs_batch）

導入・手動の実行・測定の手順は [guide/msbs-batch.md](../guide/msbs-batch.md)。

オンライン対戦ゲーム [msbs-next](https://github.com/HyperGenius/msbs-next) の定期バトルのバッチを、毎日 21:00 JST に実行する。`msbs_batch` グループのホストに適用する。**本番の DB（Neon）に接続し、結果を書き込む。**

| 構成 | 内容 |
|---|---|
| `/var/lib/msbs-batch/` | 専用のユーザー `msbs-batch`（ログイン不可）のホーム。`0700` |
| `/var/lib/msbs-batch/msbs-next/` | msbs-next のクローン（`main`） |
| `/var/lib/msbs-batch/msbs-next/backend/.env` | DB の接続文字列と Slack 通知の設定（`msbs-batch` の `0600`）。role が全体を書き込むので、手で足した行は消える |
| `/var/lib/msbs-batch/uv-<バージョン>/`・`.local/bin/uv` | uv と、そのリンク |
| `/etc/systemd/system/msbs-batch.{service,timer}` | 毎日の実行 |
| `/usr/local/libexec/msbs-batch-metrics` | 実行の結果と timer の状態を、下のメトリクスに書く（`ExecStopPost`。失敗・タイムアウト・メモリ不足でも動く） |
| `/run/compose-metrics/msbs_batch.prom` | メトリクス（Alloy の textfile コレクタが読む。tmpfs） |

| 変数 | 既定 | 内容 |
|---|---|---|
| `msbs_batch_database_url` | `vault_msbs_batch_database_url` | DB の接続文字列 |
| `msbs_batch_slack_webhook_url` | `vault_msbs_batch_slack_webhook_url`（なければ空） | バトル結果を送る Slack の Webhook URL。空なら通知しない |
| `msbs_batch_notify_user_ids` | `vault_msbs_batch_notify_user_ids`（なければ空） | 結果を通知するユーザー（Clerk の User ID）のリスト |
| `msbs_batch_frontend_base_url` | `https://msbs-next.liber-biz.com` | 通知に載せるリンクの先頭 |
| `msbs_batch_timer_enabled` | `false` | 毎日の実行。`false` にすると timer を止め、失敗・未実行の通知も止める（手動の実行はできる） |
| `msbs_batch_schedule` | `*-*-* 21:00:00 Asia/Tokyo` | 実行する時刻（systemd の `OnCalendar`）。msbs-next の画面のカウントダウンと同じ時刻 |
| `msbs_batch_timeout` | `1h` | 実行時間の上限 |
| `msbs_batch_uv_version` / `msbs_batch_uv_sha256` | `0.8.20` / … | uv のバージョンと、配布ファイルの SHA-256 |

- 処理の内容と実行スクリプト（`backend/scripts/local_batch/run.sh`）は msbs-next にある。`run.sh` は実行のたびに `main` を最新にするので、msbs-next を更新しても Ansible を実行しなくてよい
- 例外は uv のバージョン。msbs-next は `backend/pyproject.toml` の `required-version` 以外の uv では動かない。**msbs-next で uv を上げたら、`msbs_batch_uv_version` と `msbs_batch_uv_sha256` も直して実行する**
- Python は、msbs-next が指定するバージョンを uv がホームに入れる。OS の Python は使わない
- Docker は使わない。`main` が変わるたびにイメージをビルドし直さずに済むため
- 21:00 は録画と重なるため、CPU とディスクの優先度を最低にする。メモリが足りないときは、カーネルがこのバッチを先に止めるようにする（`OOMScoreAdjust`）
- 目安: rpi-01 では、1 つのバトル（50 機）に約 7 分、メモリは最大で約 670 MB かかった（2026-12-28）
- 名前解決がときどき失敗するため、role のダウンロードとクローン、`run.sh` の `git pull` と DB への接続は、失敗すると数分のあいだ繰り返す。バトルの処理は繰り返さない
- 書き込めるのは `/var/lib/msbs-batch` だけ
- 電源が切れていて逃した回は、次の起動時に実行する（`Persistent=true`）
- 失敗しても、エントリーは DB に残り、次の実行で処理される
- 失敗したときと、30 時間成功していないときは、Slack に通知する（条件は [grafana-cloud.md](grafana-cloud.md)）。エントリーがない日は成功として扱う
- メトリクスの書き出しだけは root で動かす（`ExecStopPost=+`）。書き込み先の `/run/compose-metrics` は root のもので、ほかの role と共有しているため。`RuntimeDirectory=` は所有者を `msbs-batch` に変えてしまうので使わない
- msbs-next が Slack に送るのは、処理したバトルの結果だけ。文面と送る条件は msbs-next の `docs/features/battle-result-notification.md` にある。送信に失敗しても、結果は保存され、再送はしない
- **ほかの場所で同時に実行しない**（Mac の launchd、msbs-next の GitHub Actions の手動実行）。同じバトルを二重に処理する恐れがある
- ログは journald（RAM 上）にだけ残り、再起動で消える

| メトリクス | 内容 |
|---|---|
| `msbs_batch_last_run_timestamp_seconds` | 最後の実行が終わった時刻 |
| `msbs_batch_last_success_timestamp_seconds` | 最後に成功した時刻。再起動の後は、次に成功するまで出ない |
| `msbs_batch_last_success` | 最後の実行の成否（成功は 1、失敗は 0）。`systemctl stop` で途中で止めた場合も 0 |
| `msbs_batch_last_duration_seconds` | 最後の実行の処理時間 |
| `msbs_batch_timer_enabled_timestamp_seconds` | timer を有効にした時刻。無効なら 0。実行のたびと、role の実行時に書く |
