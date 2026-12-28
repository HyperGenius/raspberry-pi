# msbs-next の定期バトルの手順

仕様（構成・変数・挙動）は [spec/msbs-batch.md](../spec/msbs-batch.md)。

## 導入する

timer を止めたまま導入し、手動の実行で確かめてから有効にする。

### 1. role を実行する

```sh
ansible-vault edit inventories/home/vault.yml      # vault_msbs_batch_database_url を追加（msbs-next の backend/.env の NEON_DATABASE_URL と同じ値）
ansible-playbook playbooks/site.yml --limit rpi-01 --tags msbs_batch --ask-vault-pass
```

ほかのサービスのコンテナは再起動しない。

### 2. 録画のない時間に、手動で実行して測る

本番の DB に書き込む。エントリー済みのバトルを、21:00 を待たずにその場で処理する。

Pi で実行する。終わるまで、メモリの最大値を 1 秒ごとに読む。

```sh
sudo systemctl start --no-block msbs-batch
sleep 1
while systemctl is-active msbs-batch | grep -q activating; do
  pid=$(pgrep -u msbs-batch -f '^[^ ]*python.* scripts/run_batch.py') && grep VmHWM "/proc/$pid/status"
  sleep 1
done | tail -1

journalctl -u msbs-batch -n 60 --no-pager   # Starting から Finished までが処理時間
```

`VmHWM` が、使ったメモリの最大値。`Finished` の代わりに `Failed` と出たら失敗している。エントリーがないとバトルを処理しないので、エントリーした後に測る。

### 3. timer を有効にする

`inventories/home/host_vars/rpi-01.yml` の `msbs_batch_timer_enabled` を `true` にして、もう一度 role を実行する。

```sh
systemctl list-timers msbs-batch.timer   # 次の実行時刻
```

録画に影響しそうなら、`msbs_batch_schedule` で時刻をずらす。画面のカウントダウンは 21:00 のまま変わらない。

## バトル結果を Slack に通知する

vault に 2 つの項目を足して、role を実行する。値の取得方法は `vault.yml.example` を参照。

```sh
ansible-vault edit inventories/home/vault.yml      # vault_msbs_batch_slack_webhook_url と vault_msbs_batch_notify_user_ids を追加
ansible-playbook playbooks/site.yml --limit rpi-01 --tags msbs_batch --ask-vault-pass
```

次にバトルを処理したときから届く。すぐ確かめるなら、エントリーしてから `sudo systemctl start msbs-batch` を実行する（21:00 を待たずに、本番のバトルを処理する）。

```sh
journalctl -u msbs-batch --no-pager | grep Slack   # 「バトル結果を Slack に通知しました」
```

やめるときは、vault の 2 つの項目を消して role を実行する。

## 止める

- 一時的に止める: `sudo systemctl stop msbs-batch.timer`（Ansible の実行か、Pi の再起動で有効に戻る）。30 時間成功しないと Slack に通知される
- 止めたままにする: `msbs_batch_timer_enabled: false` にして role を実行する。失敗・未実行の通知も止まる

## 失敗の通知を確認する

role を実行し、Terraform を適用（[setup-monitoring.md](setup-monitoring.md)）した後に確かめる。

Pi で、始まった直後に止めて失敗させる。バトルの処理が始まる前に止まる。

```sh
sudo systemctl start --no-block msbs-batch && sleep 1 && sudo systemctl stop msbs-batch
cat /run/compose-metrics/msbs_batch.prom   # msbs_batch_last_success 0
```

5 分ほどで Slack に「定期バトルの失敗」が届く。次に成功すると解決の通知が届く。すぐ確かめるなら `sudo systemctl start msbs-batch` を実行する（21:00 を待たずに、本番のバトルを処理する）。

## 失敗したとき

失敗すると、Slack に「定期バトルの失敗」が届く。
`journalctl -u msbs-batch` で原因を見る（ログは再起動で消える）。直したら `sudo systemctl start msbs-batch` で実行し直せる。

| ログ | 対応 |
|---|---|
| `Required uv version ... does not match` | msbs-next が uv を上げた。[spec](../spec/msbs-batch.md) のとおり `msbs_batch_uv_version` と `msbs_batch_uv_sha256` を直す |
| `main ブランチではありません` / `Not possible to fast-forward` | クローンを手で変えた。`/var/lib/msbs-batch/msbs-next` を消して、role を実行する |
| `Slack に通知できませんでした` / `Slack がエラーを返しました` | バトルの結果は保存されている。404 なら Webhook が無効なので、発行し直して vault を直す |
| `Could not resolve host` / `could not translate host name` | 名前解決の失敗。最後に `Finished` が出ていれば問題ない。`Failed` なら、もう一度実行する |
| `Failed to upload analysis log` | 問題ない。解析用のログを GCS に保存しないため、バトルを処理するたびに出る |
