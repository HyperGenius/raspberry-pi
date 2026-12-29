# 共同編集のメモ（roles/silverbullet）

導入・`sb`（CLI）・Claude Code での使い方・復元の手順は [guide/silverbullet.md](../guide/silverbullet.md)。

[SilverBullet](https://silverbullet.md/) を Docker で動かし、使い捨てのドキュメント（メモ、Issue を起票する前の整理、開発のマイルストーン）を、人はブラウザ、Claude Code は `sb` で編集する。仕様と正本は各リポジトリ（GitHub）に置く。`silverbullet` グループのホスト（`hosts.yml`）だけに適用する。**LAN の中だけで使う。**

| 構成 | 内容 |
|---|---|
| `/opt/silverbullet/compose.yml` | docker compose の定義（秘密情報は含まない） |
| `/etc/systemd/system/silverbullet.service` | `docker compose up` / `down` を行う。初期設定が済んでいなければ起動しない |
| Docker の volume `silverbullet_data` | ページ（Markdown）、変更の履歴（Git）、アカウント、検索の索引。SD カードの p3 |
| `/usr/local/libexec/silverbullet-backup`、`/etc/systemd/system/silverbullet-backup.{service,timer}` | データを毎日バックアップする。`RequiresMountsFor` で USB のマウントを待つ |
| `silverbullet_backup_dir`（既定 `/mnt/data/silverbullet-backup`） | バックアップ（`root` の `0700`） |

| 変数 | 既定 | 内容 |
|---|---|---|
| `silverbullet_image` | `ghcr.io/silverbulletmd/silverbullet:3.0.1-slim` | イメージ（バージョンを固定する）。`-slim` は Chromium なし |
| `silverbullet_http_port` | `8082` | ブラウザと API のポート |
| `silverbullet_base_url` | `""`（必須。`rpi-01` は `http://192.168.10.55:8082`） | ブラウザで開く URL。違う URL ではログインできない。最初の初期設定のときにだけ使われる |
| `silverbullet_user` | `silverbullet`（`rpi-01` は `genius`） | 管理者（1 人だけ）。最初の初期設定のときにだけ使われる |
| `silverbullet_password` | vault の `vault_silverbullet_password` | 管理者のパスワード（8 文字以上）。最初の初期設定のときにだけ使われる |
| `silverbullet_space` | `memo` | 最初に作るスペースの名前。URL は `<silverbullet_base_url>/memo/` |
| `silverbullet_cpu_shares` | `512` | CPU の配分の重み（録画・エンコードに譲る） |
| `silverbullet_backup_keep` | `14` | 残すバックアップの世代の数 |
| `silverbullet_backup_schedule` | `*-*-* 04:40:00` | バックアップの時刻（systemd の `OnCalendar`。5 分以内のランダムな遅れがある） |

- **初期設定の画面を LAN に出さない**: SilverBullet は、データが空だと、開いた人が管理者になれる画面を出す。そのため、ポートを公開しない一時コンテナ（`silverbullet-setup`）で管理者とスペースを作ってから、サービスを起動する。`silverbullet.service` は `users.json` がなければ起動しない
- データは USB ではなく SD カードの p3 に置く（理由は [freshrss.md](freshrss.md) と同じ）。USB が外れても動き続ける（その間のバックアップは失敗する）
- パスワードはコンテナの環境変数や `compose.yml` に書かず、標準入力で渡す。変えるときは Dashboard で変える
- サーバーは UID 1000 で動かす（イメージは `/data` の所有者で動くので、新しい volume の所有者を最初に変える）
- 変更は自動で Git にコミットされる（スペースの revisions）。画面から過去の版を見られる
- バックアップに、検索の索引（作り直される）とログイン中のセッションは入れない。復元したらログインし直す
- **MCP は無効のまま使う**: Claude Code は、HTTPS でも localhost でもない相手への OAuth の認証情報の送信を拒否するため、LAN の HTTP では接続できない（2026-12-28、Claude Code 2.1.358 で確認）。代わりに、公式の CLI の `sb` と API トークンを使う
- HTTP で使うので、オフラインでは編集できない
- 更新の確認（silverbullet.md への通信）は無効にしている。新しいバージョンは [CHANGELOG](https://silverbullet.md/CHANGELOG) で確認する
- 実行前に、`docker compose` が使えること、`silverbullet_backup_dir` の親が USB の ext4 上にあることを確認する。最後に、認証なしではスペースを読めないことを確認する。スペースを認証なしで読める設定にすると、Ansible が失敗する
- 単独で実行する場合は `--tags silverbullet`。監視の対象に加えるため、初回は `alloy` も実行する

## 運用規約

- スペースはリポジトリごとに分け、名前をリポジトリ名に合わせる。リポジトリに関係しないメモは `memo` に置く。最初の `memo` 以外は Ansible では作らず、Dashboard で作る
- LAN の外に公開しない（ルーターのポートを開けない）。HTTP なので、ほかで使っているパスワードを使わない
- 秘密情報（パスワード、トークン、API キー）をページに書かない。通信は暗号化されず、Claude Code が読んだ内容は Anthropic に送られる
- 決まったことは Issue か `docs/` に移し、ページにはリンクだけを残す。リポジトリからこのページへはリンクしない（使い捨てで、LAN の外から読めない）
- マイルストーンの進捗は GitHub を正とし、ページには順番・理由・迷っている点だけを書く
- `docker volume rm silverbullet_data` や `docker compose down -v` を実行しない（ページと履歴が消える）
- バックアップを SFTPGo で公開する場所（`/mnt/share` など）に置かない（パスワードのハッシュを含む）
