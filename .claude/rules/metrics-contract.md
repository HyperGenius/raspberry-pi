---
paths:
  - "roles/alloy/**"
  - "roles/plex/**"
  - "roles/article_summary/**"
  - "roles/msbs_batch/**"
  - "inventories/**/monitoring/**"
  - "scripts/**"
  - "windows/alloy/**"
  - "terraform/grafana-cloud/**"
---

# メトリクスの契約

メトリクスの名前・ラベルは、出す側と使う側（`terraform/grafana-cloud` の `alerts.tf` `dashboard.tf` `dashboards/`）の契約。**変えるときは両方を同じ PR で直す。**

| メトリクス | 出す側 |
|---|---|
| `copy_recordings_*`（`reason` の値を含む） | `scripts/Copy-Recordings.ps1`（Windows） |
| `plex_cleanup_*` | `roles/plex` の `plex-cleanup` |
| `article_summary_*` | `roles/article_summary` の `article-summary-metrics` |
| `msbs_batch_*` | `roles/msbs_batch` の `msbs-batch-metrics` |
| `compose_container_*` | `roles/alloy` の `compose-metrics` |
| `node_*` | `roles/alloy` の Alloy（`alloy_collectors`） |

- `copy_recordings_*` は出す側が Windows、使う側が Mac の作業になる。片側だけで変えない
- 次の値をそろえる
  - `alloy_filesystem_mount_points`（Ansible）と `mount_points`（Terraform）
  - `alloy_job` と `job`
  - `windows/alloy/config.alloy.tmpl` の `job` と `copy_recordings_job`
- Alloy を適用するホストを増やしたら、Terraform の `instances` と `mount_points` にも足す
- 送る系列と頻度を増やしすぎない（Grafana Cloud の無料枠。収集の間隔は 60 秒より短くしない）

仕様は `docs/spec/alloy.md` `docs/spec/grafana-cloud.md` `docs/spec/windows-scripts.md`。
