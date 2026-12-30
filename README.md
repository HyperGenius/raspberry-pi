# raspberry-pi

Raspberry Pi のプロビジョニング用 IaC（Ansible）と、監視（Grafana Cloud）の設定（Terraform）、録画を受け取る Windows PC 側のスクリプト（PowerShell）。

自宅の Raspberry Pi 4 で、ファイル共有（SFTPGo）、テレビの録画（Mirakurun + EPGStation）、動画の配信（Plex）、RSS リーダー（FreshRSS）と記事の要約、共同編集のメモ（SilverBullet）を動かす。すべて LAN の中だけで使う。

## 構成

| ディレクトリ | 内容 |
|---|---|
| `inventories/home/` | ホスト一覧（`hosts.yml`）、変数（`group_vars/` `host_vars/`）、秘密情報（`vault.yml`。Git 管理外） |
| `playbooks/` | `site.yml`（エントリポイント）、`prepare_sd.yml`（初回起動前に Mac 上で SD カードの bootfs を準備する） |
| `roles/` | Ansible の role（[仕様](#仕様docsspec)を参照） |
| `terraform/grafana-cloud/` | Grafana Cloud のダッシュボード・アラート・Slack への通知 |
| `bin/` | Mac 用のスクリプト（`vault-pass`: vault のパスワードをキーチェーンから取り出す） |
| `scripts/` | Windows PC 用の PowerShell スクリプト（録画のコピー、エンコードの登録、アップロード、スリープ、Alloy の導入） |
| `windows/` | Windows PC 側の設定のテンプレート（Alloy、タスクスケジューラ、Amatsukaze） |
| `docs/` | 仕様（`spec/`）と手順（`guide/`） |

## 使い方

Mac で実行する。初めて使うときは、先に [Raspberry Pi の準備](docs/guide/setup-pi.md)を行う（vault のパスワードをキーチェーンに登録し、vault と SD カードを作る）。

```sh
ansible-galaxy collection install -r requirements.yml

# 全台（sftpgo・epgstation・freshrss・silverbullet・msbs_batch・monitoring グループのホストがあるため vault のパスワードが必要）
ansible-playbook playbooks/site.yml

# 特定のホストだけ
ansible-playbook playbooks/site.yml --limit rpi-01

# 特定の role だけ（タグは role の名前。vault が必要かは各 role の仕様を見る）
ansible-playbook playbooks/site.yml --limit rpi-01 --tags docker --check --diff   # 予定を確認
ansible-playbook playbooks/site.yml --limit rpi-01 --tags docker
```

ダッシュボードとアラートは Terraform で反映する（[監視の準備](docs/guide/setup-monitoring.md)）。

## 手順（docs/guide）

| やりたいこと | ドキュメント |
|---|---|
| SD カードを準備して Pi を起動する、Pi を追加する | [setup-pi.md](docs/guide/setup-pi.md) |
| 監視を準備する、アラートを変える、通知を止める | [setup-monitoring.md](docs/guide/setup-monitoring.md) |
| Windows PC で録画のコピー・エンコード・アップロードを自動化する、テキストを音声にする | [setup-windows.md](docs/guide/setup-windows.md) |
| ファイル共有のユーザーを追加する、API で使う、ライブラリを移す | [sftpgo.md](docs/guide/sftpgo.md) |
| チャンネルスキャン、Plex の登録、視聴済みの自動削除 | [tv.md](docs/guide/tv.md) |
| 記事の仕分け、フィードの追加、復元、Claude の API キーの更新 | [rss.md](docs/guide/rss.md) |
| メモを Claude Code と共同編集する、`sb` を入れる、復元 | [silverbullet.md](docs/guide/silverbullet.md) |
| msbs-next の定期バトルを動かす、止める、処理時間とメモリを測る | [msbs-batch.md](docs/guide/msbs-batch.md) |

## 仕様（docs/spec）

| 対象 | ドキュメント |
|---|---|
| `common` `static_ip` `sd_partition` `sd_longevity` `usb_storage` `docker` `time_sync` | [base-system.md](docs/spec/base-system.md) |
| `bootfs`（`prepare_sd.yml` が使う） | [setup-pi.md](docs/guide/setup-pi.md) |
| `sftpgo`（ファイル共有） | [sftpgo.md](docs/spec/sftpgo.md) |
| `epgstation`（録画） | [epgstation.md](docs/spec/epgstation.md) |
| `plex`（動画の配信、視聴済みの削除） | [plex.md](docs/spec/plex.md) |
| `freshrss`（RSS リーダー） | [freshrss.md](docs/spec/freshrss.md) |
| `rss_embedding`（記事の埋め込み） | [rss-embedding.md](docs/spec/rss-embedding.md) |
| `article_summary`（記事の要約） | [article-summary.md](docs/spec/article-summary.md) |
| `silverbullet`（共同編集のメモ） | [silverbullet.md](docs/spec/silverbullet.md) |
| `msbs_batch`（msbs-next の定期バトル） | [msbs-batch.md](docs/spec/msbs-batch.md) |
| `alloy`（メトリクスの収集） | [alloy.md](docs/spec/alloy.md) |
| `terraform/grafana-cloud`（ダッシュボード・アラート） | [grafana-cloud.md](docs/spec/grafana-cloud.md) |
| `scripts/` `windows/`（Windows PC） | [windows-scripts.md](docs/spec/windows-scripts.md) |
| 音声合成（TTS）の検証（Windows PC） | [windows-tts.md](docs/spec/windows-tts.md) |
