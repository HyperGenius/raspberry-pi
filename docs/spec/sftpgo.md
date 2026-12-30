# ファイル共有（roles/sftpgo）

ユーザーの追加、API の使い方、ライブラリの移動の手順は [guide/sftpgo.md](../guide/sftpgo.md)。

[SFTPGo](https://github.com/drakkan/sftpgo) を Docker で動かし、USB のディレクトリ（既定 `/mnt/data/encoded`。`rpi-01` ではライブラリ用の `/mnt/share/encoded`。`sftpgo_folders` で追加できる）を LAN に公開する。ブラウザ（Web クライアント）に加えて、REST API と WebDAV で一覧・取得・アップロードができる。`sftpgo` グループのホスト（`hosts.yml`）だけに適用する。

| 構成 | 内容 |
|---|---|
| `/opt/sftpgo/compose.yml` | docker compose の定義（イメージのバージョンは `sftpgo_image` で固定） |
| `/opt/sftpgo/users.json` | ユーザーの定義（`sftpgo_users` から生成。`root:<gid>` の `0640`） |
| `/etc/systemd/system/sftpgo.service` | `docker compose up` / `down` を行う。`RequiresMountsFor` で USB のマウントを待つ |
| `sftpgo_tmp_dir`（既定 `/mnt/data/.sftpgo-tmp`） | アップロード中の一時ファイル（コンテナの `/tmp`） |
| Docker の volume `sftpgo_data` | SFTP のホスト鍵（SFTP を有効にした場合） |

| 変数 | 既定 | 内容 |
|---|---|---|
| `sftpgo_image` | `drakkan/sftpgo:v2.7.6` | イメージ（バージョンを固定する） |
| `sftpgo_share_dir` | `/mnt/data/encoded`（`rpi-01` は `library_dir`） | 公開するディレクトリ（USB の ext4 上）。`root: empty` にしたユーザー以外の `/` になる |
| `sftpgo_folders` | `{}` | 追加で公開するディレクトリ（`名前: ホストのパス`。USB の ext4 上。`sftpgo_share_dir` と同じパスでもよい）。ユーザーの `virtual_folders` で見せる |
| `sftpgo_tmp_dir` | `/mnt/data/.sftpgo-tmp` | 一時ファイルの置き場所（USB 上、`sftpgo_share_dir` の外） |
| `sftpgo_uid` / `sftpgo_gid` | `1000` / `1000` | コンテナの UID / GID（アップロードしたファイルの所有者） |
| `sftpgo_http_port` | `8080` | REST API と Web クライアント（`0` で無効） |
| `sftpgo_webdav_port` | `10080` | WebDAV（`0` で無効） |
| `sftpgo_sftp_port` | `0` | SFTP（`0` で無効。22 は sshd が使う） |
| `sftpgo_allowed_networks` | `[]` | 接続を許可するネットワーク（CIDR）。空なら制限しない |
| `sftpgo_users` | `[]` | ユーザーの一覧（`name` / `password_hash` / `permissions` / `virtual_folders` / `root` / `allowed_networks`） |

ユーザーは `host_vars/<host>.yml` に書き、パスワードのハッシュは vault に置く。

```yaml
sftpgo_share_dir: /mnt/share/encoded
sftpgo_allowed_networks: [192.168.10.0/24]
sftpgo_folders:
  recorded: /mnt/data/recorded
  status: /mnt/share/library-status   # ライブラリの状態（roles/plex の plex-library-status が作って書く）
  data: /mnt/share/encoded   # ライブラリ（rpi-01 は library_dir。「ライブラリの置き場所」を参照）
  share: /mnt/share
sftpgo_users:
  - name: encoder
    password_hash: "{{ vault_sftpgo_encoder_password_hash }}"  # openssl passwd -6 で生成し、vault に置く
    root: empty           # / を空にして、virtual_folders（recorded と encoded）だけを表示する
    permissions:          # パスごとの権限（SFTPGo の permissions）
      /: [list]
      /recorded: [list, download, delete]
      /encoded: [list, upload, create_dirs]
      /status: [list, download]
    virtual_folders:      # 仮想パス: sftpgo_folders の名前
      /recorded: recorded
      /encoded: data
      /status: status
  - name: genius
    password_hash: "{{ vault_sftpgo_genius_password_hash }}"
    root: empty
    permissions:
      /: [list]
      /data: [list, download]
      /share: ["*"]       # virtual_folders の仮想パスの権限は必ず書く
      /share/encoded: [list, download]   # ライブラリが /mnt/share の下にあるので、/share からは読み取りのみにする
    virtual_folders:      # 仮想パス: sftpgo_folders の名前
      /data: data
      /share: share
```

- 権限は `list`（一覧）、`download`、`upload`（新規のみ）、`overwrite`（上書き）、`delete`、`rename`、`create_dirs` など。`"*"` は全権限。`/sub` のようにパスごとに変えられる
- `sftpgo_folders` のディレクトリは、`virtual_folders` に書いたユーザーにだけ見える（SFTPGo の virtual folders）。仮想パスは `/share` のように `/` の直下にする。仮想パスの権限を `permissions` に書かないと SFTPGo は `/` の権限を引き継ぐため、書いていなければ失敗させる
- `root` は `share_dir`（既定。`/` が `sftpgo_share_dir`）か `empty`。`empty` の `/` はコンテナ内の tmpfs（root の所有・`0755`）で、virtual folders だけが表示される。`/` には書き込めない（SD カードにも書かない）
- ユーザーは `users.json` だけで定義する（SFTPGo の memory プロバイダ。DB を持たない）。`sftpgo_users` から消したユーザーはログインできなくなる。Web 管理画面は無効にしている。管理者は無効（status 0）なものを 1 人だけ置く（管理者が 1 人もいないと、Web クライアントが初期設定画面にリダイレクトされて使えないため）
- Web クライアントでの共有リンク（ログインなしでアクセスできる）、パスワードの変更、二要素認証などは無効にしている（再起動で消えるため）
- アップロードはアトミック（同じディレクトリの `.sftpgo-upload.*` に書き、完了したらリネームする）。途中のファイルは元の名前では現れない。コンテナが強制終了した場合などに `.sftpgo-upload.*` が残ることがある
- multipart のアップロード（Web クライアントからのアップロード、`POST /api/v2/user/files`）は、一時ファイルを `sftpgo_tmp_dir` に書いてから移す。SD カードには書かない
- 実行前に、`docker compose` が使えること、`sftpgo_share_dir`・`sftpgo_folders` と `sftpgo_tmp_dir` の親が USB の ext4（`/` 以外のマウント）上にあることを確認する（満たさなければ何も変更せずに失敗する）。UID `sftpgo_uid` が `sftpgo_share_dir`・`sftpgo_folders` に書き込めない場合は `[要確認]` を表示する（chown はしない）
- bind mount は `create_host_path: false` にし、systemd のユニットで USB のマウントを待つ。USB がマウントされていなければ起動しない（SD カード上のディレクトリを公開しない）
- `compose.yml` / `users.json` を変更すると、`sftpgo.service` を再起動してコンテナを作り直す（接続中の転送は切れる）
- 最後に、コンテナの bind mount が `sftpgo_share_dir`、`sftpgo_folders`、`sftpgo_tmp_dir`、`users.json` だけであること、`users.json` を読み込めたこと（ログに `data loading failed` がないこと）、`/healthz` が `ok` を返すことを確認する
- vault を読み込むため、実行には [vault のパスワード](../guide/setup-pi.md#vault-のパスワードをキーチェーンに登録する)が必要。vault は `sftpgo` タグのタスクでだけ読み込むので、`--tags docker` などでは不要
- 単独で実行する場合は `--tags sftpgo`

## ライブラリの置き場所（`library_dir`）

エンコード済みのファイル（SFTPGo の `/encoded`、Plex のライブラリ）は、録画データ（`/mnt/data/recorded`）とは別のディスクに置く。録画は約 20GB/日、エンコード済みは約 2GB/日で、`/mnt/data` は録画の一時置き場に専念させる（録画は PC が毎日移動する）。`host_vars/rpi-01.yml` の `library_dir`（既定 `/mnt/share/encoded`）に、SFTPGo の `sftpgo_share_dir`・`sftpgo_folders.data` と Plex の `plex_media_dirs` を向けている。

- **外付けストレージを足したら、`usb_storage_devices` に追加して `library_dir` のパスだけを変える。** SFTPGo の仮想パス `/encoded` と、Plex のコンテナ内のパス `/data/encoded` は変わらないので、PC 側の設定も Plex のライブラリ設定も変えない（視聴履歴も残る）
- ライブラリが `/mnt/share` の下にあるため、`genius` の `/share/encoded` からも見える。`genius` は `/share` を全権限で使うので、`/share/encoded` だけ読み取りのみにしている（人が誤って消さない）
- ライブラリのディレクトリは、UID 1000 が書ける所有者で作っておく（role は chown しない）

## 運用規約

- 公開するディレクトリは USB の ext4 配下の必要なものに限定する
- 認証を必須にする（匿名アクセスを許可しない）。`sftpgo_allowed_networks` で LAN に限定する
- 削除・上書きの権限（`delete` / `overwrite` / `rename`）は必要なユーザーにだけ与える。API からの削除は取り消せない
- Pi 上の処理（エンコードなど）と API が同じディレクトリに同時に書き込む場合は、書き込み先を分ける（例: API は `uploads/` に書く）
