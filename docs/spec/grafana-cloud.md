# ダッシュボード・アラート（terraform/grafana-cloud）

準備・適用・通知の確認・サイレンスの手順は [guide/setup-monitoring.md](../guide/setup-monitoring.md)。

roles/alloy が送るメトリクスのダッシュボードとアラートを、Grafana Cloud に [Terraform の Grafana プロバイダ](https://registry.terraform.io/providers/grafana/grafana/latest/docs)で作る。容量不足・高温・メモリ不足・低電圧・Pi の停止・USB ストレージの未マウント・サービスとコンテナの停止、Plex の視聴済み削除の未実行・失敗、msbs-next の定期バトルの失敗・未実行、Windows の Copy-Recordings の未実行・失敗を Slack に通知する。Ansible の `grafana.grafana` コレクションにはアラートルールのモジュールがないため、Terraform を使う（`terraform plan` で差分を確認でき、コードから消したリソースは Grafana Cloud からも消える）。

| リソース | 内容 |
|---|---|
| `grafana_folder.raspberry_pi` | フォルダ「Raspberry Pi」（ダッシュボードとアラートルールを置く） |
| `grafana_dashboard.raspberry_pi` | ダッシュボード「Raspberry Pi」（`dashboards/raspberry-pi.json.tftpl`） |
| `grafana_contact_point.slack` | Slack の通知先（Incoming Webhook） |
| `grafana_notification_policy.root` | 通知ポリシー（すべてのアラートを Slack に送る。スタックに 1 つだけ） |
| `grafana_rule_group.raspberry_pi` | アラートルール（1 分ごとに評価する） |
| `data.grafana_data_source.prometheus` | Grafana Cloud の Prometheus（スタックに最初からある。名前で参照し、UID は直書きしない） |

ダッシュボード（`instance` を変数にしていて、ホストを切り替えられる）:

- CPU 使用率・メモリ使用率・CPU の温度（現在の値のゲージと推移）
- 低電圧（表示している期間に `rpi_volt` の警告があったか）
- ストレージ（`/`・`/var/lib/docker`・`/mnt/data`・`/mnt/share`）の使用率・空き容量・空き容量の推移
- マウント・サービス・コンテナの状態の推移（state timeline。マウントの空白はマウントされていない期間）
- Copy-Recordings（Windows。`instance` の変数とは関係なく、届いているものすべて）: 最終実行・最終成功からの経過、終わり方（`reason`）の推移、コピー件数
- ゲージの赤はアラートのしきい値（変数）に合わせる

アラートルール（しきい値・継続時間は変数。Slack の通知文には summary のホスト名・マウント先・現在の値が入る）:

| ルール | 条件（既定） | 変数 |
|---|---|---|
| 空き容量の不足 | 空き容量（`avail / size`）が 10% 未満の状態が 5 分続く（マウント先ごと） | `disk_free_percent` / `disk_free_for` |
| 空き容量の不足（マウント先、GiB） | `disk_free_gib_overrides` のマウント先（既定 `/mnt/data`）の空きが 30 GiB 未満の状態が 5 分続く。録画は約 20GB/日で、PC が回収しないと約 1.5 日で埋まるので、割合（10%）より早く通知する。割合のルールも残る | `disk_free_gib_overrides` / `disk_free_for` |
| CPU の高温 | CPU の温度が 75℃ を超えた状態が 5 分続く | `cpu_temp_celsius` / `cpu_temp_for` |
| メモリの不足 | 使えるメモリ（`MemAvailable / MemTotal`）が 10% 未満の状態が 5 分続く | `memory_available_percent` / `memory_available_for` |
| メトリクスが届かない | `instances` のホストのメトリクスが 10 分届かない（Pi の停止・ネットワーク断・Alloy の停止） | `instances` / `no_metrics_for` |
| 低電圧 | `rpi_volt` の低電圧の警告（スロットリングの原因）を検知した | `undervoltage_for` |
| マウントされていない | `mount_points` のマウント先のメトリクスが 5 分届かない（ホストのほかのメトリクスは届いている） | `mount_points` / `mount_missing_for` |
| 読み取り専用のマウント | マウント先が読み取り専用になった（ext4 は I/O エラーで切り替わる） | `readonly_for` |
| サービスの停止 | `alloy_compose_units` の unit が inactive / failed の状態が 5 分続く | `service_down_for` |
| コンテナの停止 | unit が active なのに、compose ファイルにあるコンテナが動いていない状態が 5 分続く | `container_down_for` |
| コンテナの異常 | コンテナのヘルスチェックが unhealthy の状態が 5 分続く | `container_unhealthy_for` |
| コンテナの再起動の繰り返し | コンテナが 15 分に 2 回を超えて再起動した | `container_restarts` / `container_restarts_window` |
| コンテナの状態を取得できない | `compose-metrics` のファイルが 5 分更新されない、または読み込めない | `container_metrics_stale_for` |
| Plex の視聴済み削除が実行されていない | 最後の実行（`plex_cleanup_last_run_timestamp_seconds`）から 30 時間経った（timer の停止・Pi の停止。一度も実行されていなければ検知できない） | `plex_cleanup_no_run_for` |
| Plex の視聴済み削除の失敗 | 最後の実行が失敗（`plex_cleanup_last_success` が 0。Plex の API を読めない・削除できない）の状態が 5 分続く。次の実行で成功すると解決する | `plex_cleanup_failed_for` |
| Claude の API キーの期限 | 記事の要約に使うキーの期限（`article_summary_api_key_expires_on`）まで 7 日を切った。期限が空なら通知しない | `article_summary_key_expiry_days` |
| Claude の API キーが無効 | 記事の要約の最後の実行で、API がキーを拒否した（401。`article_summary_last_auth_error` が 1）状態が 5 分続く。次の実行で成功すると解決する | `article_summary_failed_for` |
| 記事の要約の失敗 | 最後の実行が 401 以外で失敗（`article_summary_last_success` が 0。残高の不足・障害など）の状態が 5 分続く。次の実行で成功すると解決する | `article_summary_failed_for` |
| 記事の要約が実行されていない | 最後の実行（`article_summary_last_run_timestamp_seconds`）から 30 時間経った（timer の停止・Pi の停止。一度も実行されていなければ検知できない） | `article_summary_no_run_for` |
| 定期バトルの失敗 | msbs-next の定期バトルの最後の実行が失敗（`msbs_batch_last_success` が 0。タイムアウト・メモリ不足を含む）の状態が 5 分続く。次の実行で成功すると解決する | `msbs_batch_failed_for` |
| 定期バトルが成功していない | 最後の成功（`msbs_batch_last_success_timestamp_seconds`）と timer を有効にした時刻の、遅いほうから 30 時間経った（timer の停止・Pi の停止）。最後の実行が失敗している間は「定期バトルの失敗」だけを通知する | `msbs_batch_no_success_for` |
| Copy-Recordings が実行されていない | 最後の実行から 26 時間経った（タスクスケジューラ・PC・Alloy の停止） | `copy_recordings_no_run_for` |
| Copy-Recordings の成功が続いていない | 実行はされているが、最後の成功から 48 時間経った（成功したことがない場合を含む） | `copy_recordings_no_success_for` |
| Copy-Recordings の失敗 | `reason` が `config` / `epgstation` / `auth` / `failed` / `delete_stopped` の状態が 30 分続く（`recording` は異常ではない） | `copy_recordings_failed_for` |

| 変数 | 既定 | 内容 |
|---|---|---|
| `grafana_url` | （必須・sensitive） | スタックの URL（`https://<stack>.grafana.net`） |
| `grafana_auth` | （必須・sensitive） | Terraform 用のサービスアカウントのトークン |
| `slack_webhook_url` | （必須・sensitive） | Slack の Incoming Webhook の URL |
| `prometheus_data_source_name` | `grafanacloud-<stack>-prom` | Prometheus のデータソース名（スタックの URL から決める） |
| `job` | `integrations/node_exporter` | `job` ラベル（roles/alloy の `alloy_job`） |
| `instances` | `["rpi-01"]` | 停止を検知するホスト（roles/alloy を適用したホスト） |
| `copy_recordings_job` | `copy-recordings` | Copy-Recordings のメトリクスの `job` ラベル（`windows/alloy/config.alloy.tmpl`） |
| `repeat_interval` | `4h` | 同じアラートを繰り返し通知する間隔 |
| `disk_free_gib_overrides` | `{ "/mnt/data" = 30 }` | 空き容量（GiB）で早めに通知するマウント先とそのしきい値（割合のルールとは別に増える。マウント先ごとに 1 ルール） |
| `mount_points` | `{ "rpi-01" = ["/", "/var/lib/docker", "/mnt/data", "/mnt/share"] }` | マウントされているべきマウント先（ホストごと。roles/alloy の `alloy_filesystem_mount_points` にそろえる） |

- Pi が止まるとほかのルールはデータがなくなるが、通知は「メトリクスが届かない」だけにする（ほかのルールの `no_data_state` は `OK`）。クエリの失敗は `Error`（DatasourceError）として通知する
- 「メトリクスが届かない」は `absent_over_time` で判定するため、ホストを `instances` に並べる（Alloy を適用したホストを増やしたら追加する）。USB が外れてマウント先のメトリクスが届かなくなった場合は「マウントされていない」で通知する
- 「マウントされていない」は、同じ期間にそのホストの `node_uname_info` が届いているときだけ発火する。同じ scrape のサンプルなので、Pi 全体が止まったときは「メトリクスが届かない」だけが通知される。「コンテナの状態を取得できない」も、2 分以内に届いた値だけで判定し、Pi の停止とは重複させない
- USB が外れると、マウント → unit（`RequiresMountsFor`）→ コンテナの順に止まる。「コンテナの停止」は unit が active のときだけ判定し、unit の停止は「サービスの停止」で通知する（起動中の activating はどちらも通知しない）
- Copy-Recordings のルールは `instance`（PC 名）を一覧にせず、届いているものを対象にする。最後の実行・成功の時刻は `max_over_time(...[7d])` で見るため、Alloy が止まって系列が消えても未実行を通知できる（PC を一度も送っていない場合は検知できない）。「成功が続いていない」は、実行されているときだけ判定し、「実行されていない」と重複させない。`recording` の後にタスクスケジューラの再試行で `ok` になれば「失敗」は発火しないか解決する
- 定期バトルのルールは、`msbs_batch_timer_enabled: false` で止めている間（`msbs_batch_timer_enabled_timestamp_seconds` が 0）は通知しない。`systemctl stop` で一時的に止めただけなら通知する。Pi の再起動でメトリクスが消えても、最後の値を 7 日前まで見るので、再起動だけでは通知しない
- 高温によるスロットリング（85℃ から）は、その手前の「CPU の高温」で通知する
- アラートはフォルダと名前でまとめて（`group_by`）、30 秒待ってから送る
- Terraform で作ったアラートルール・通知先・通知ポリシーは画面では編集できない（provisioned）。ダッシュボードは画面で変えられるが、次の `apply` で戻る
- state はローカル（`terraform/grafana-cloud/terraform.tfstate`）に置く。Webhook URL などが含まれるため Git 管理外（`.gitignore`）にし、消さないこと（消すと既存のリソースを管理できなくなる）

## 運用規約

- ダッシュボード・アラート・通知の変更は Terraform で行う（画面で変えても次の `apply` で戻る）。ダッシュボードを画面で作り直した場合は、JSON を書き出して `dashboards/raspberry-pi.json.tftpl` に反映する（`${...}` は Terraform が埋めるため、Grafana の変数は `$instance` の形で書く）
- サービスアカウントのトークンは Terraform 専用にし、Alloy のトークン（`metrics:write` だけ）とは分ける
- Terraform・プロバイダのバージョンを上げるときは `versions.tf` を変え、`terraform init -upgrade` と `terraform providers lock -platform=darwin_arm64 -platform=darwin_amd64 -platform=linux_amd64 -platform=linux_arm64` で `.terraform.lock.hcl` を更新してコミットする
- アプリのログのアラートはここでは扱わない（ログの収集の Issue で扱う）
