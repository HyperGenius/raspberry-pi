---
paths:
  - "roles/**"
  - "playbooks/**"
  - "inventories/**"
---

# Ansible

仕様は `docs/spec/`（role との対応は README.md の「仕様」の表）。変える前に、対象の role のページを読む。

- 前提（マウント、機器、ディレクトリの権限など）は最初に確認し、満たさなければ何も変更せずに失敗させる
- 既存のデータがあるディスクに mkfs しない。既存のファイルを chown しない（所有者が合わなければ `[要確認]` を表示するか、失敗させる）
- 最後に、設定が実際に効いていることを確認するタスクを置く（サービスの起動だけで済ませない）
- 再実行で `changed=0` になるようにする。`--check` でも途中で壊れないようにする
- role には同じ名前のタグを付け、単独で実行できるようにする。実機が必要な role には `hardware` タグも付ける
- vault は、必要なタグのタスクでだけ読み込む（`playbooks/site.yml` の `pre_tasks`）。vault を使わない role の実行にパスワードを求めない
- パスワード・トークン・API キーを、コマンドの引数やログに出さない。コンテナには標準入力かファイルで渡し、環境変数でしか渡せないとき（EPGStation の DB）は `compose.yml` を `root` の `0600` にする。新しい秘密情報は `vault.yml.example` に項目を足す
- 実行の順序は `playbooks/site.yml` のコメントに従う（`common` が先頭、`sd_partition` → `docker` など）
- `epgstation` `plex` `sftpgo` の設定を変えて実行すると、コンテナが再起動し、録画・再生・転送が止まる。実機に反映する前にユーザーに確認する
