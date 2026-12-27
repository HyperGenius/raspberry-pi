# 録画サーバー（EPGStation）・メディアサーバー（Plex）の手順

仕様は [spec/epgstation.md](../spec/epgstation.md) と [spec/plex.md](../spec/plex.md)。

## EPGStation を導入する

```sh
ansible-vault edit inventories/home/vault.yml      # vault_epgstation_db_password を追加
ansible-playbook playbooks/site.yml --limit rpi-01 --tags epgstation --ask-vault-pass
```

### チャンネルスキャン

チャンネルスキャン（初回とチャンネルが変わったときだけ。地上波で数分〜十数分かかる）:

```sh
# Mirakurun が channels.yml を書き換え、そのまま使われる
curl -X PUT "http://192.168.10.55:40772/api/config/channels/scan?type=GR&setDisabledOnAdd=false&refresh=true"
```

スキャンの結果を固定する場合は、`/opt/epgstation/mirakurun/channels.yml` の内容を `host_vars` の `epgstation_channels` に書く（以降は Ansible が channels.yml を書き、スキャンで書き換えても次の実行で元に戻る）。

- ブラウザ: `http://192.168.10.55:8888/`（EPGStation）
- Mirakurun: `http://192.168.10.55:40772/`

## Plex を導入する

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags plex
```

### サーバーを登録する

初回だけ、サーバーを Plex のアカウントに登録する（未登録のサーバーは LAN の他の PC からは設定できないことがあるので、Pi 自身（127.0.0.1）として接続する）:

```sh
# Mac から SSH のポートフォワードで接続したまま、ブラウザで http://127.0.0.1:32400/web を開く
ssh -o HostKeyAlias=rpi-01 -i ~/.ssh/id_ed25519_rp4 -L 32400:127.0.0.1:32400 genius@192.168.10.55
```

1. Plex のアカウントでサインインし、サーバーに名前を付ける
2. ライブラリを追加する（種類は「その他のビデオ」か「テレビ番組」、フォルダはコンテナ内のパス `/data/encoded`）
3. 登録したら、もう一度 Ansible を実行する（`[要確認]` が出ないこと、設定が戻っていないことを確認する）

以降は LAN 内のクライアント（Plex のアプリ、ブラウザの `http://192.168.10.55:32400/web`）から、同じアカウントでサインインして使う。

### 視聴済みの自動削除を始める（plex-cleanup）

- **導入の手順**（`plex_cleanup_dry_run` は `true` が既定）
  1. `ansible-playbook playbooks/site.yml --limit rpi-01 --tags plex`（Plex の登録・ライブラリの作成が済んでいること）
  2. `sudo systemctl start plex-cleanup` → `journalctl -u plex-cleanup -n 50` で、`[dry-run] 削除する:` に出ているファイルが想定どおり（視聴済みで、猶予期間を過ぎたもの）かを確かめる
  3. `host_vars` に `plex_cleanup_dry_run: false` を書いて、もう一度 `--tags plex` を実行する
- 最初の実行で消す件数が `plex_cleanup_max_deletes` を超えるときは、数日に分けて消える。急ぐなら、一時的に上限を上げて `sudo systemctl start plex-cleanup` を実行する
- 一時的に止めるときは `sudo systemctl stop plex-cleanup.timer`（Ansible を実行すると有効に戻る）。やめるときは `plex_cleanup_enabled: false`。見返したいファイルは、Plex で「未視聴にする」か、PC から上げ直す（台帳の行を消す）
