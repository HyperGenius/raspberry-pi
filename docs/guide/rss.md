# RSS（FreshRSS・埋め込み・要約）の手順

仕様は [spec/freshrss.md](../spec/freshrss.md)、[spec/rss-embedding.md](../spec/rss-embedding.md)、[spec/article-summary.md](../spec/article-summary.md)。

## FreshRSS

### 導入する

```sh
ansible-vault edit inventories/home/vault.yml      # vault_freshrss_password / vault_freshrss_api_password を追加
ansible-playbook playbooks/site.yml --limit rpi-01 --tags freshrss,alloy --ask-vault-pass
```

`http://192.168.10.55:8081/` を PC・スマホのブラウザで開き、`freshrss_user` でログインする。最初の記事は、次の定期取得（最大 30 分後）で入る。すぐに取得するには次を実行する。

```sh
docker exec --user www-data freshrss cli/actualize-user.php --user genius
```

### 仕分け

2 段階で仕分ける。

1. **1 周目**: タイトルだけを見て、👍（読みたい）・👎（興味がない）・🤔（内容を見ないと判断できない）のどれかを付ける。記事は開かない
2. **2 周目**: 翌朝、サイドバーのラベル 🤔 を開き、要約（[記事の要約](#記事の要約article-summary)を参照）を読んで 👍 か 👎 を付ける。🤔 は外さない（「タイトルでは判断できない記事」の教師データになる）

「設定 → 表示」の記事のアイコンの表で、「上段」の「要約」とラベルのアイコンの列を有効にすると、記事を開かずに、一覧で要約を読んでラベルを付けられる。

ラベルは、記事のラベルのメニューから選ぶ。PC では、記事を開いて `L` キーでラベルのメニューを開き、続けて数字キーで選べる（キーの割り当ては「設定 → ショートカット」）。

### フィードを追加・削除する

- 画面から追加・削除してよい。Ansible は、`feeds.opml` の内容が変わったときにだけインポートする
- インポートは追加だけで、`feeds.opml` から消したフィードは解除されない。解除は画面で行い、`feeds.opml` からも消す（残っていると、次に `feeds.opml` を変えたときに戻る）。フィードを解除すると、その記事はラベル付きのものも消える
- 画面での変更を反映するには、次の出力を見て `feeds.opml` を直す。**公開リポジトリなので、トークン入りの URL など非公開のフィードは書かない**

```sh
docker exec --user www-data freshrss cli/export-opml-for-user.php --user genius
```

### ラベル付きの記事を API で取り出す

Google Reader 互換 API を使う。

```sh
B=http://192.168.10.55:8081/api/greader.php
read -rs PASS                      # API 用のパスワード
AUTH=$(curl -s --data-urlencode "Email=genius" --data-urlencode "Passwd=$PASS" $B/accounts/ClientLogin | sed -n 's/^Auth=//p')

# %F0%9F%91%8D は 👍、%F0%9F%91%8E は 👎。続きがあれば応答に continuation があるので、&c=<continuation> を付けて取得する
curl -s -H "Authorization: GoogleLogin auth=$AUTH" "$B/reader/api/0/stream/contents/user/-/label/%F0%9F%91%8D?n=100" \
  | jq '.items[] | {title, url: .canonical[0].href, summary: .summary.content}'
```

`summary` はフィードが配信している本文か要約（HTML）。フィードによっては短い（Hacker News はコメントへのリンクだけ）。

### バックアップと復元

毎日、DB（`cli/db-backup.php` で書き出したもの）と設定を `freshrss-<日時>.tar.gz` に固める。書き出した DB を検査してから保存し、古い世代を消す。すぐに実行するには `sudo systemctl start freshrss-backup`、結果は `journalctl -u freshrss-backup`。失敗しても Slack には通知されないので、ときどき `sudo ls -l /mnt/data/freshrss-backup` で日付を確かめる。

復元（今のデータは、バックアップの時点の内容に置き換わる）:

```sh
# SD カードを作り直した場合は、先に Ansible（--tags freshrss）でコンテナを作る
sudo sh -c 'docker exec -i freshrss tar -xzf - -C /var/www/FreshRSS/data < /mnt/data/freshrss-backup/freshrss-<日時>.tar.gz'
docker exec --user www-data freshrss cli/db-restore.php --delete-backup --force-overwrite
sudo systemctl restart freshrss
```

パスワードもバックアップの時点に戻る。API 用は、もう一度 Ansible を実行すると vault の値になる。

### イメージを更新する

`sudo systemctl start freshrss-backup` でバックアップを取ってから、`freshrss_image` を変えて `--tags freshrss` を実行する（データは volume に残る）。

## 記事の埋め込み（rss-embedding）

### 実行する

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags rss_embedding --ask-vault-pass

# rpi-01 で実行。すぐに取り込む（初回はすべての記事を計算する）
sudo systemctl start --no-block rss-embedding
journalctl -fu rss-embedding
```

失敗しても Slack には通知されない。ときどき `systemctl status rss-embedding rss-embedding-backup` で結果を確かめる。

### DB の中身を見る

```sh
DB=/var/lib/docker/volumes/rss_embedding_data/_data/rss.sqlite
sudo python3 -m sqlite3 $DB "SELECT label, COUNT(*) FROM labels GROUP BY label"
sudo python3 -m sqlite3 $DB "SELECT feed_title, COUNT(*), SUM(body IS NULL) FROM articles GROUP BY feed_title"
sudo python3 -m sqlite3 $DB "SELECT model, kind, COUNT(*), SUM(truncated) FROM embeddings GROUP BY model, kind"
```

### DB を復元する

今の DB は、バックアップの時点の内容に置き換わる。その後の記事とラベルは、FreshRSS に残っていれば次の実行で入る。

```sh
# SD カードを作り直した場合は、先に Ansible（--tags freshrss,rss_embedding）を実行し、rss-embedding を一度動かして volume を作る
sudo systemctl stop rss-embedding.timer rss-embedding.service
D=/var/lib/docker/volumes/rss_embedding_data/_data
sudo rm -f $D/rss.sqlite-journal
sudo install -m 0644 /mnt/data/rss-embedding-backup/rss-embedding-<日時>.sqlite $D/rss.sqlite
sudo systemctl start rss-embedding.timer
sudo systemctl start --no-block rss-embedding
```

## 記事の要約（article-summary）

### 要約を導入する

1. [Claude Console](https://platform.claude.com/) でクレジットを購入し（最低 $5。自動追加は無効にする）、API キーを作る
2. vault に `vault_anthropic_api_key` を追加し、キーに期限があれば `host_vars` に `article_summary_api_key_expires_on` を書いて、実行する

```sh
ansible-vault edit inventories/home/vault.yml
ansible-playbook playbooks/site.yml --limit rpi-01 --tags freshrss,rss_embedding,article_summary --ask-vault-pass

# rpi-01 で実行。翌朝を待たずに、ラベルを取り込んで要約する
sudo systemctl start rss-embedding && sudo systemctl start --no-block article-summary
journalctl -fu article-summary
```

キーがないと `article_summary` のタスクで失敗する（`--tags` を付けずに `site.yml` を実行したときも同じ）。

### API キーの更新

期限が切れると API が 401 を返し、新しい要約が増えなくなる。🤔 の記事はあきらめた扱いにならず、キーを更新した後の実行で処理される。

1. Claude Console で新しいキーを作る（古いキーはまだ消さない）
2. vault の `vault_anthropic_api_key` と、`inventories/home/host_vars/rpi-01.yml` の `article_summary_api_key_expires_on` を**両方**変える（期限のないキーなら `""`）
3. `ansible-playbook playbooks/site.yml --limit rpi-01 --tags article_summary --ask-vault-pass`
4. rpi-01 で `sudo systemctl start article-summary` を実行し、成功することを確かめる（期限の日付もこの実行でメトリクスに反映され、通知が解消する）
5. Claude Console で古いキーを消す

### 要約の結果を確認する

失敗・未実行・キーの期限は Slack に通知される（[spec/grafana-cloud.md](../spec/grafana-cloud.md) を参照）。「要約なし」の記事や、月の利用額の上限に達したときは通知されないので、次の結果で確かめる。

```sh
DB=/var/lib/docker/volumes/rss_embedding_data/_data/rss.sqlite
# 今月の利用額（USD）
sudo python3 -m sqlite3 $DB "SELECT COUNT(*), ROUND(SUM(cost_usd), 4) FROM api_usage WHERE requested_at >= unixepoch('now', 'start of month')"
# 要約の取得率と、作れなかった理由
sudo python3 -m sqlite3 $DB "SELECT status, source, reason, COUNT(*) FROM summaries GROUP BY 1, 2, 3 ORDER BY 4 DESC"
# あきらめた記事を、次の実行でもう一度試す
sudo python3 -m sqlite3 $DB "DELETE FROM summaries WHERE status = 'failed'"
```
