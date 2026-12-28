---
paths:
  - "roles/docker/**"
  - "roles/sftpgo/**"
  - "roles/epgstation/**"
  - "roles/plex/**"
  - "roles/freshrss/**"
  - "roles/silverbullet/**"
  - "roles/rss_embedding/**"
  - "roles/article_summary/**"
---

# Docker で動かす role

- イメージのバージョンを固定する（`latest` を使わない）
- USB のディレクトリを使うコンテナは、bind mount を `create_host_path: false` にし、systemd の unit に `RequiresMountsFor` を書く。USB が外れたときに SD カードへ書かせない
- 大きなファイルは USB の ext4 に置く。`/var/lib/docker`（SD カードの p3）はイメージ、コンテナ、小さな DB だけに使う
- LAN の外に公開しない。Plex のリモートアクセスと Relay は無効のままにする
- volume を消すコマンド（`docker volume rm`、`docker compose down -v`）を実行しない。手順にも書かない
- EPGStation の「クリーンアップ」（`POST /api/recorded/cleanup`）を実行しない（DB にない録画ファイルがすべて消える）
- SFTPGo の `delete` `overwrite` `rename` の権限を、必要のないユーザーに与えない
- 録画を優先する。ほかの処理は CPU の重みを下げる（`*_cpu_shares`）
- docker compose で動かす role を増やしたら、`inventories/home/group_vars/monitoring/main.yml` の `alloy_compose_units` に足す
