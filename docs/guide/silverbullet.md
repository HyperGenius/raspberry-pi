# 共同編集のメモ（SilverBullet）の手順

仕様（構成・変数・運用規約）は [spec/silverbullet.md](../spec/silverbullet.md)。

## 導入する

```sh
ansible-vault edit inventories/home/vault.yml      # vault_silverbullet_password（8 文字以上）を追加
ansible-playbook playbooks/site.yml --limit rpi-01 --tags silverbullet,alloy --ask-vault-pass
```

`http://192.168.10.55:8082/memo/` を PC・スマホのブラウザで開き、`silverbullet_user` でログインする。

## Claude Code から使う

### 1. API トークンを発行する

`http://192.168.10.55:8082/.dashboard/users` を開き、ユーザーを選んで「API tokens」で作る（名前は PC ごとに分ける。例: `mac`）。トークンは一度しか表示されない。不要になったら同じ画面で消す。

### 2. `sb` を入れて、トークンを登録する

サーバーと同じバージョンを入れる。トークンはクリップボードから渡し、コマンドの履歴に残さない。

```sh
# Mac（~/.local/bin に入る）
curl -fsSL https://silverbullet.md/install-sb.sh | sh -s -- --version 3.0.1
pbpaste | sb space add http://192.168.10.55:8082/memo --name memo --auth token
sb fs ls
```

```powershell
# Windows（未検証）
$env:SB_VERSION = "3.0.1"; irm https://silverbullet.md/install-sb.ps1 | iex
Get-Clipboard | sb space add http://192.168.10.55:8082/memo --name memo --auth token
sb fs ls
```

### 3. Claude Code に使い方を教える

どのリポジトリからも使うので、`~/.claude/CLAUDE.md` に書く。例:

```markdown
## 使い捨てのドキュメント（SilverBullet）

メモ、Issue を起票する前の整理、開発のマイルストーンは、`sb --space memo` で SilverBullet に置く。仕様と正本は GitHub のリポジトリ。

- 一覧 `sb fs ls inbox/`、検索 `sb search <語>`、読む `sb fs read inbox/<名前>.md`
- 新規は `sb fs write --create inbox/<名前>.md < file`。`--overwrite` は使わない
- 直すときは、`sb fs stat <path> --json` の `revision` を控えてから読み、`sb fs edit <path> --revision '<revision>' --old ... --new ...` で必要な箇所だけを変える。`revision_conflict` になったら、人が編集しているので読み直す
- 決まったことは Issue か docs/ に移し、ページにはリンクだけを残す
- 秘密情報は書かない。ページの削除は、頼まれたときだけ行う
```

## ページを整理する

- 書きかけは `inbox/`、終わったものと 30 日触っていないものは `archive/` に置く
- 間違えて変えた・消したページは、画面の履歴（revisions）から戻せる

## バックアップと復元

毎日、ページ・履歴・設定を `silverbullet-<日時>.tar.gz` に固め、中身を検査してから古い世代を消す。すぐに実行するには `sudo systemctl start silverbullet-backup`、結果は `journalctl -u silverbullet-backup`。失敗しても Slack には通知されないので、ときどき `sudo ls -l /mnt/data/silverbullet-backup` で日付を確かめる。

復元（同じ名前のページと設定は、バックアップの時点の内容に置き換わる）:

```sh
# SD カードを作り直した場合は、先に Ansible（--tags silverbullet）でコンテナを作る
sudo sh -c 'docker exec -i silverbullet tar -xzf - -C /data < /mnt/data/silverbullet-backup/silverbullet-<日時>.tar.gz'
sudo systemctl restart silverbullet
```

パスワードと API トークンもバックアップの時点に戻る。

## イメージを更新する

`sudo systemctl start silverbullet-backup` でバックアップを取ってから、`silverbullet_image` を変えて `--tags silverbullet` を実行する（データは volume に残る）。`sb` も同じバージョンに上げる。
