# 監視（roles/alloy）

Grafana Cloud の準備と導入の手順は [guide/setup-monitoring.md](../guide/setup-monitoring.md)。

[Grafana Alloy](https://grafana.com/docs/alloy/latest/) をホストに apt で導入し、ストレージの容量・CPU の温度・CPU・メモリの使用率と、docker compose のサービス・コンテナの状態を Grafana Cloud（無料枠）の Prometheus に送る。`monitoring` グループのホスト（`hosts.yml`）だけに適用する。ダッシュボード・アラート（Slack への通知）は Terraform で管理する（[grafana-cloud.md](grafana-cloud.md) を参照）。

| 構成 | 内容 |
|---|---|
| `/etc/apt/sources.list.d/grafana.sources` | Grafana の apt リポジトリ（`apt.grafana.com`） |
| `/etc/alloy/config.alloy` | Alloy の設定（収集 → ラベル付け → filesystem の絞り込み → 送信） |
| `/etc/alloy/grafana-cloud-token` | Grafana Cloud のトークン（`root:alloy` の `0640`。`config.alloy` の `local.file` で読み込む） |
| `/etc/systemd/system/alloy.service.d/10-raspberry-pi.conf` | ExecStart を置き換え、WAL を `/run/alloy/data`（tmpfs）に置き、UI を `127.0.0.1:12345` だけで待ち受ける |
| `/usr/local/libexec/compose-metrics` | compose ファイルにあるコンテナの状態を `/run/compose-metrics/compose.prom`（tmpfs）に書き出す（`alloy_compose_units` があるときだけ） |
| `/etc/systemd/system/compose-metrics.{service,timer}` | `compose-metrics` を 1 分ごとに root で実行する（`alloy_compose_units` があるときだけ） |

| 変数 | 既定 | 内容 |
|---|---|---|
| `alloy_version` | `1.20.1` | Alloy のバージョン（パッケージは hold する） |
| `alloy_remote_write_url` / `_username` / `_token` | （`group_vars/monitoring` から vault を参照） | Grafana Cloud の Prometheus の送信先・インスタンス ID・トークン |
| `alloy_instance` | `inventory_hostname` | `instance` ラベル（`rpi-01` など） |
| `alloy_job` | `integrations/node_exporter` | `job` ラベル（Grafana Cloud の Linux Server インテグレーションと同じ） |
| `alloy_scrape_interval` | `60s` | 収集の間隔（Grafana Cloud の 1 DPM に合わせる。短くしない） |
| `alloy_collectors` | `cpu`, `meminfo`, `loadavg`, `filesystem`, `thermal_zone`, `hwmon`, `uname` | 有効にするコレクタ（ほかは無効） |
| `alloy_filesystem_mount_points` | `/`, `/var/lib/docker`, `/mnt/data`, `/mnt/share` | 容量を送るマウント先（SD カードの p2・p3 と USB） |
| `alloy_compose_units` | `[]`（`group_vars/monitoring` で、ホストが所属する sftpgo / epgstation / plex / freshrss / silverbullet グループから決める） | docker compose を起動する unit。空でなければ `systemd`・`textfile` コレクタを加える |

| 見たいもの | メトリクス |
|---|---|
| ストレージの容量 | `node_filesystem_avail_bytes` / `node_filesystem_size_bytes`（`mountpoint` ラベル） |
| CPU の温度 | `node_thermal_zone_temp{type="cpu-thermal"}`（`node_hwmon_temp_celsius` も同じ値） |
| 低電圧の警告 | `node_hwmon_in_lcrit_alarm_volts{chip="soc:firmware_raspberrypi_hwmon"}`（1 で低電圧） |
| CPU 使用率 | `node_cpu_seconds_total` |
| メモリ使用率 | `node_memory_MemAvailable_bytes` / `node_memory_MemTotal_bytes` |
| マウントの状態 | `node_filesystem_readonly`（1 で読み取り専用。マウントされていなければ系列がない） |
| サービスの状態 | `node_systemd_unit_state{name="sftpgo.service",state="active"}` など（`alloy_compose_units` の unit だけ） |
| コンテナの状態 | `compose_container_up`（1 で running）・`compose_container_unhealthy`（1 で unhealthy）・`compose_container_restart_count`（`unit`・`project`・`service`・`container` ラベル） |
| コンテナの状態の更新 | `node_textfile_mtime_seconds`・`node_textfile_scrape_error` |

- **WAL を SD カードに書かない**: パッケージの ExecStart（`/usr/lib/alloy/alloy-wrapper`）は `--storage.path=/var/lib/alloy/data` を固定で付けるため、drop-in で `alloy run` を直接起動し、`/run/alloy/data`（tmpfs）に置く。サービスの再起動では消えないが（`RuntimeDirectoryPreserve`）、OS の再起動で未送信のデータとともに消える。rpi-01 では 1 分に約 130 系列で、WAL は数十 KB
- USB のマウントは待たない（USB が外れても、SD カードの容量・温度などは送り続ける）
- サービス（unit）の状態は `systemd` コレクタで送る。`unit_include` で `alloy_compose_units` だけに絞る（全 unit を送ると系列が増えるため、`alloy_collectors` には `systemd`・`textfile` を入れない）
- unit は `Type=oneshot` + `RemainAfterExit=yes` なので、起動後にコンテナが落ちても active のまま。そのため、コンテナの状態は `compose-metrics` で別に送る。各 unit の `WorkingDirectory` で `docker compose config` を実行して動いているべきコンテナを決め、`docker container inspect` の状態と合わせて書き出す。compose down で削除されたコンテナや、Docker が止まっているときも 0（動いていない）になる。失敗したときはファイルを更新しない（Grafana の「コンテナの状態を取得できない」で通知される）
- textfile コレクタは `/run/compose-metrics`（`alloy_compose_metrics_dir`）の `*.prom` を全部読む。`roles/plex` の `plex-cleanup`、`roles/article_summary`、`roles/msbs_batch` もここに `plex_cleanup.prom`・`article_summary.prom`・`msbs_batch.prom` を書く（1 日 1 回）。「コンテナの状態を取得できない」は `node_textfile_mtime_seconds` の最新を見るので、これらの更新の直後（数分）は、`compose.prom` が止まっていても検知が遅れる
- `compose-metrics` は 1 回あたり CPU を約 1 秒使う（大半は `docker compose config`）。rpi-01 では送る系列が約 40 増えた（unit 15・コンテナ 15・ほか）
- exporter はマウント先を除外の正規表現でしか絞れないため、`prometheus.relabel` で `alloy_filesystem_mount_points` 以外の `node_filesystem_*` を捨てる（`/run`・`/tmp`・`/boot/firmware` などは送らない）
- 匿名の利用統計の送信（`--disable-reporting`）は無効にしている
- `config.alloy` は `alloy validate` で検証してから置く。drop-in・`config.alloy`・トークンを変更すると Alloy を再起動する
- パッケージは hold し、`apt upgrade`（unattended-upgrades を含む）でバージョンが変わらないようにする。上げるときは `alloy_version` を変える
- `alloy_compose_units` の unit がなければ失敗させる（sftpgo などの role を先に実行する）。`alloy_compose_units` が空なら、`compose-metrics` の timer とファイルを削除する
- 最後に、Alloy の全コンポーネントが正常であること、`127.0.0.1:12345` 以外で待ち受けていないこと、WAL が tmpfs 上にあること、`alloy_compose_units` のすべての unit とコンテナの状態が収集されていること、Grafana Cloud への送信に成功していること（`prometheus_remote_storage_samples_total` − `prometheus_remote_storage_samples_failed_total` が 0 より大きい）を確認する。トークンの誤り（401）などで送信できなければ失敗させる
- `--check` では、Alloy が未インストールの場合はインストールの予定を表示してそこで止まる
- 単独で実行する場合は `--tags alloy`（または `--tags monitoring`）

## 運用規約

- Grafana Cloud のトークンは `metrics:write` だけにする（読み取りや管理の権限を付けない）。Terraform（terraform/grafana-cloud）のトークンとは分ける
- 容量を送るマウント先を増やすときは `alloy_filesystem_mount_points` に追加する（絞り込みを外して全部送らない）。terraform/grafana-cloud の `mount_points` にも追加する
- docker compose で動かす role を増やすときは、`group_vars/monitoring` の `alloy_compose_units` にグループを追加する
- アプリのログの収集はこの role の対象外（別 Issue で扱う）
