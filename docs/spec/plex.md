# メディアサーバー（roles/plex）

サーバーの登録と、視聴済みの削除の導入の手順は [guide/tv.md](../guide/tv.md)。

[Plex Media Server](https://www.plex.tv/) の公式イメージ（[plexinc/pms-docker](https://github.com/plexinc/pms-docker)）を Docker で動かし、USB のディレクトリ（既定 `/mnt/data/encoded`。`rpi-01` では `/mnt/share/encoded`）をライブラリとして LAN に配信する。`plex` グループのホスト（`hosts.yml`）だけに適用する。**LAN の中だけで使う**（リモートアクセス・Relay は無効にする）。

| 構成 | 内容 |
|---|---|
| `/opt/plex/compose.yml` | docker compose の定義（イメージのバージョンは `plex_image` で固定。`network_mode: host`） |
| `/etc/systemd/system/plex.service` | `docker compose up` / `down` を行う。`RequiresMountsFor` で USB のマウントを待つ |
| `plex_data_dir`/`config`（既定 `/mnt/data/plex/config`） | DB・メタデータ・サムネイル・`Preferences.xml`（コンテナの `/config`） |
| `plex_data_dir`/`transcode`（既定 `/mnt/data/plex/transcode`） | トランスコードの一時ファイル（コンテナの `/transcode`） |
| `plex_media_dirs` の `source` | ライブラリ（コンテナの `/data/<name>` に読み取り専用でマウントする） |

| 変数 | 既定 | 内容 |
|---|---|---|
| `plex_image` | `plexinc/pms-docker:1.43.4.10903-e5521bd8c` | イメージ（バージョンを固定する） |
| `plex_data_dir` | `/mnt/data/plex` | Plex のデータ（USB の ext4 上） |
| `plex_media_dirs` | `[{name: encoded, source: /mnt/data/encoded}]`（`rpi-01` は `library_dir`） | ライブラリにするディレクトリ（USB の ext4 上） |
| `plex_uid` / `plex_gid` | `1000` / `1000` | Plex の UID / GID（`plex_data_dir` の所有者） |
| `plex_cpu_shares` | `512` | CPU の配分の重み（Docker の既定は `1024`）。cgroup v2 の `cpu.weight` では 59（既定は 100） |
| `plex_preferences` | 下記 | サーバーの設定（Plex の API で設定する） |
| `plex_cleanup_enabled` | `true` | 視聴済みの削除（下記）を入れる。`false` なら timer とスクリプトを削除する |
| `plex_cleanup_dry_run` | `true` | `true` の間は何も消さず、消すものをログに出すだけ。**結果を確かめてから `false` にする** |
| `plex_cleanup_grace_days` | `7` | 視聴済みになってから消すまでの日数 |
| `plex_cleanup_max_deletes` | `30` | 1 回に消す件数の上限（残りは次の実行で消す） |
| `plex_cleanup_schedule` | `*-*-* 04:30:00` | 実行する時刻（systemd の `OnCalendar`。10 分以内のランダムな遅れがある） |

`plex_preferences` の既定（画面で変えても次の実行で戻る。ここにない設定は画面で変えてよい）:

| 設定 | 値 | 内容 |
|---|---|---|
| `PublishServerOnPlexOnlineKey` | `false` | リモートアクセス（UPnP でルーターのポートを開ける）を無効にする |
| `RelayEnabled` | `false` | Relay（plex.tv 経由の中継。ポートを開けなくても外から使える）を無効にする |
| `DlnaEnabled` | `false` | DLNA（認証なしでライブラリを LAN に公開する）を無効にする |
| `FSEventLibraryUpdatesEnabled` | `true` | ファイルが追加されたら自動でスキャンする |
| `GenerateBIFBehavior` / `GenerateChapterThumbBehavior` / `LoudnessAnalysisBehavior` | `never` | ビデオプレビューのサムネイル・チャプターのサムネイル・音量の解析をしない（Pi の CPU では重い） |

- Pi では Plex のハードウェアトランスコードは使えない（Plex が Pi のエンコーダに対応していない）。ソフトウェアのトランスコードは 720p でも間に合わないことがあるので、**ダイレクト再生（とコンテナの変換だけのダイレクトストリーム）を前提にする**。ライブラリの動画（H.264 / AAC の mkv・mp4）はそのまま再生できる。クライアントの画質の設定は「オリジナル」にする（下げるとトランスコードになる）
- 実行前に、`docker compose` が使えること、`plex_data_dir` の親とライブラリのディレクトリが USB の ext4（`/` 以外のマウント）上にあること、UID `plex_uid` がライブラリのディレクトリを読めることを確認する（満たさなければ何も変更せずに失敗する。chown はしない）
- `network_mode: host` で動かす（LAN 内のクライアントからの自動検出（GDM、32410〜32414/udp）のため）。Web と API は 32400/tcp
- `plex_preferences` は Plex の API（`/:/prefs`）で読み書きする（再起動しない）。`Preferences.xml` を直接書き換えないのは、Plex が既定値の設定をファイルから消して書き戻すため。サーバーを登録した後は、`Preferences.xml` のサーバーのトークン（`PlexOnlineToken`）で API を使う
- EPGStation と同じ Pi で動かすため、CPU の重みを下げている（録画・エンコードと取り合ったときに譲る）。メモリの上限は設定しない（Pi の cgroup ではメモリのコントローラが無効）
- `compose.yml` を変更すると `plex.service` を再起動してコンテナを作り直す（再生中のものは止まる）
- 最後に、コンテナがホストのネットワークで起動していること、bind mount が `plex_data_dir` の下とライブラリだけで、ライブラリが読み取り専用であること、Plex のユーザーでライブラリを読めること、`plex_preferences` が反映されていることを確認する。サーバーが未登録なら `[要確認]` を表示する
- コンテナのログに出る `Critical: libusb_init failed` は、USB のチューナー（Plex の DVR 機能）を探せないだけなので無視してよい
- vault は使わない。単独で実行する場合は `--tags plex`

## 視聴済みのファイルを自動で削除する（plex-cleanup）

エンコード済みのライブラリ（Pi）を増やし続けないため、Plex で視聴済みのファイルを一定期間後に削除する。PC にマスターが残る（`Upload-Encoded.ps1` の台帳があるので、消したファイルを PC が上げ直すこともない）。Plex のライブラリは読み取り専用でマウントし、Plex の「メディアの削除を許可」は使わないので、削除は Plex の外の `plex-cleanup`（`roles/plex/files/plex-cleanup`、systemd の `plex-cleanup.timer`）が行う。

| 構成 | 内容 |
|---|---|
| `/usr/local/libexec/plex-cleanup` | Plex の API でライブラリの項目を読み、視聴済みのファイルをホスト側で削除する（Python 標準ライブラリのみ） |
| `/etc/systemd/system/plex-cleanup.{service,timer}` | 毎日（`plex_cleanup_schedule`）実行する。root で動くが、書き込めるのはライブラリ（`ReadWritePaths`）とメトリクスだけ。CPU・I/O は低い優先度 |
| `/run/compose-metrics/plex_cleanup.prom` | 実行結果のメトリクス（Alloy の textfile コレクタが読む。tmpfs） |

- 対象は、`viewCount` が 1 以上で、最後に見た時刻（`lastViewedAt`）から `plex_cleanup_grace_days` 日経った項目のファイル。**未視聴のファイルは消さない**（溜まったときは `/mnt/share` の空き容量のアラートで気づく）。アカウントは 1 つの前提で、Plex のオーナーの視聴で判定する（別のアカウントで見た分は反映されない）
- 安全装置: ファイルのパスをライブラリのディレクトリ（`plex_media_dirs` の `source`）に直し、その中の通常のファイルだけを消す（`realpath` で確かめる。シンボリックリンクと `..` を含むパスは拒否）。1 回の上限 `plex_cleanup_max_deletes`。Plex の API を読めない・エラーのときは何も消さずに失敗する。消したファイルの名前・サイズ・視聴日はログに残る。消した後、空になったディレクトリも消す（ライブラリのディレクトリは残す）。消したあと Plex にライブラリのスキャンを依頼する
- Ansible は、反映のたびに `--dry-run` で実行し（何も消さない）、Plex の API を読めること・消す予定のものを表示する。API の応答が正しくなければ失敗する
- メトリクス（`plex_cleanup_*`）は Terraform のアラート「Plex の視聴済み削除が実行されていない」「Plex の視聴済み削除の失敗」が使う（[grafana-cloud.md](grafana-cloud.md)）。名前を変えるときは Terraform と同じ PR で直す

## ライブラリの状態を PC に渡す（plex-library-status）

PC の [`Upload-Encoded.ps1`](windows-scripts.md#アーカイブから-pi-のライブラリへ補充するscriptsupload-encodedps1) が、番組ごとに送る件数を決めるために読む。`plex_library_status_dir` を指定したときだけ入る（`plex_cleanup_enabled` が必要）。

| 変数 | 既定 | 内容 |
|---|---|---|
| `plex_library_status_dir` | `""`（`rpi-01` は `/mnt/share/library-status`） | `library-status.json` を置くディレクトリ（USB の ext4 上。role が作る）。SFTPGo の `encoder` に `/status` として読み取り専用で見せる |
| `plex_library_status_schedule` | `*-*-* *:05:00` | 書き出す時刻（毎時） |

- `plex-library-status.service` が `plex-cleanup --status-file` を実行する。何も消さない。書き込めるのはこのディレクトリだけ
- 内容は `generated_at`（Unix 時刻）、`free_bytes` / `total_bytes`（ライブラリのディスク）、`watched`（視聴済みのファイルの、ライブラリからの相対パス）
- Plex の API を読めないときは書かずに失敗し、前の JSON が残る。PC は古い JSON を使わないので、アップロードが止まる（視聴済みを 0 件と誤解して送りすぎることも、その逆もない）

## 運用規約

- **リモートアクセス・Relay を有効にしない**（LAN の外に公開しない）。画面で有効にしても、次の Ansible の実行で無効に戻る
- ライブラリは読み取り専用でマウントする。Plex から動画を削除・変更しない（「メディアの削除を許可」は使えない）。最適化（Optimize）・同期も Pi の CPU では使わない
- ライブラリにするディレクトリは USB の ext4 配下の必要なものに限定する
- Plex のデータ（`/mnt/data/plex`）の容量を監視する（ライブラリが大きくなると数 GB になる）
