# RSS リーダー（roles/freshrss）

導入・仕分け・フィードの管理・バックアップの手順は [guide/rss.md](../guide/rss.md)。

[FreshRSS](https://freshrss.org/) の公式イメージを Docker で動かし、技術系ニュース（日本語・英語）を集約する。記事に 👍 / 👎 / 🤔 のラベルを付けて貯め、個人用フィルタの教師データにする。`freshrss` グループのホスト（`hosts.yml`）だけに適用する。**LAN の中だけで使う。**

| 構成 | 内容 |
|---|---|
| `/opt/freshrss/compose.yml` | docker compose の定義（秘密情報は含まない） |
| `/etc/systemd/system/freshrss.service` | `docker compose up` / `down` を行う |
| `/opt/freshrss/extensions/xExtension-ArticleSummary/` | 要約を記事の先頭に表示する拡張（読み取り専用でマウントする） |
| Docker の volume `freshrss_data` | 設定と DB（SQLite）。SD カードの p3 |
| `/usr/local/libexec/freshrss-backup`、`/etc/systemd/system/freshrss-backup.{service,timer}` | データを毎日バックアップする。`RequiresMountsFor` で USB のマウントを待つ |
| `freshrss_backup_dir`（既定 `/mnt/data/freshrss-backup`） | バックアップ（`root` の `0700`） |

| 変数 | 既定 | 内容 |
|---|---|---|
| `freshrss_image` | `freshrss/freshrss:1.31.1` | イメージ（バージョンを固定する） |
| `freshrss_http_port` | `8081` | ブラウザと API のポート |
| `freshrss_base_url` | `""`（`rpi-01` は `http://192.168.10.55:8081`） | ブラウザで開く URL。最初のインストールのときにだけ使われる |
| `freshrss_user` | `freshrss`（`rpi-01` は `genius`） | ユーザー（1 人だけ） |
| `freshrss_password` / `freshrss_api_password` | vault の `vault_freshrss_password` / `vault_freshrss_api_password` | ログイン用と API 用のパスワード（8 文字以上。別にする） |
| `freshrss_cron_min` | `7,37` | フィードを取得する時刻（毎時の分） |
| `freshrss_opml_file` | `roles/freshrss/files/feeds.opml` | 初期フィード |
| `freshrss_labels` | `👍`、`👎`、`🤔` | 仕分けに使うラベル（なければ作る） |
| `freshrss_summaries_dir` | `/var/lib/article-summaries` | 記事の要約の置き場所。`roles/article_summary` が書き、拡張が読む |
| `freshrss_cpu_shares` | `512` | CPU の配分の重み（録画・エンコードに譲る） |
| `freshrss_backup_keep` | `14` | 残すバックアップの世代の数 |
| `freshrss_backup_schedule` | `*-*-* 04:50:00` | バックアップの時刻（systemd の `OnCalendar`。5 分以内のランダムな遅れがある） |

- DB は USB ではなく SD カードの p3 に置く。`/mnt/data` は USB の切断が起きたことがあり、録画で埋まることもあるため。コンテナは USB を使わないので、USB が外れても動き続ける（その間のバックアップは失敗する）
- パスワードはコンテナの環境変数や `compose.yml` に書かず、標準入力で渡す。ログイン用のパスワードはユーザーを作るときにだけ使われる。API 用は、vault の値を変えて実行すると反映される
- 記事の保持期間は FreshRSS の既定（3 か月、1 フィードあたり最大 200 件・最少 50 件）。**ラベル付きの記事は自動削除されない**（この設定が無効になっていると Ansible が失敗する）。フィードやカテゴリごとにアーカイブの設定を変えるときは、「ラベルを消去しない」を外さないこと
- 実行前に、`docker compose` が使えること、`freshrss_backup_dir` の親が USB の ext4 上にあることを確認する。最後に、API にログインできること、ラベルとフィードがあることを確認する
- `--check` では、ユーザー・ラベル・フィードの変更の予定は表示しない（FreshRSS の中にあるため）
- 単独で実行する場合は `--tags freshrss`。監視の対象に加えるため、初回は `alloy` も実行する

## 運用規約

- LAN の外に公開しない（ルーターのポートを開けない）。HTTP なので、ほかで使っているパスワードを使わない
- `docker volume rm freshrss_data` や `docker compose down -v` を実行しない（記事とラベルが消える）
- バックアップを SFTPGo で公開する場所（`/mnt/share` など）に置かない（パスワードのハッシュを含む）
