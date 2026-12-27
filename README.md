# raspberry-pi

Raspberry Pi のプロビジョニング用 IaC（Ansible）と、監視（Grafana Cloud）の設定（Terraform）。

## 構成

```
.
├── ansible.cfg               # Ansible 設定（デフォルト inventory など）
├── requirements.yml          # 依存コレクション
├── inventories/
│   └── home/                 # 環境ごとの inventory（拠点が増えたら並べて追加）
│       ├── hosts.yml         # ホスト一覧とグループ
│       ├── group_vars/       # グループ共通の変数
│       │   ├── all.yml
│       │   └── raspberry_pi/
│       │       └── main.yml
│       ├── vault.yml         # 秘密情報（ansible-vault で暗号化、Git 管理外。prepare_sd.yml と site.yml の sftpgo・epgstation・freshrss・rss_embedding・article_summary・alloy だけが読み込む）
│       ├── vault.yml.example
│       └── host_vars/        # ホスト固有の変数（1台 = 1ファイル）
│           ├── rpi-01.yml
│           └── rpi-02.yml
├── scripts/
│   ├── Copy-Recordings.ps1   # SFTPGo の録画データを Windows PC のフォルダへコピー（移動）する。ログとメトリクスのファイルも書く（PowerShell）
│   ├── Install-Alloy.ps1     # Windows PC に Grafana Alloy を導入し、Copy-Recordings.ps1 のログとメトリクスを Grafana Cloud に送る
│   └── Sleep-Computer.ps1    # Copy-Recordings.ps1 -SleepAfter から起動するタスクで、タスクが起こした PC をスリープに戻す
├── windows/
│   └── alloy/
│       └── config.alloy.tmpl # Install-Alloy.ps1 が値を埋めて配置する Alloy の設定（Windows PC 用）
├── .env.ps1.example          # Copy-Recordings.ps1・Install-Alloy.ps1 の環境変数のテンプレート（コピーした .env.ps1 は Git 管理外）
├── playbooks/
│   ├── site.yml              # エントリポイント
│   └── prepare_sd.yml        # 初回起動前に Mac 上で bootfs を準備する
├── roles/
│   ├── bootfs/               # bootfs の user-data / network-config / meta-data / cmdline.txt
│   ├── common/               # 全台共通の初期設定（hostname・タイムゾーン・共通パッケージ）
│   ├── static_ip/            # 固定IP
│   ├── sd_partition/         # SD カードのパーティション構成（root の拡張と Docker 用領域）
│   ├── sd_longevity/         # SD カードの延命（swap を zram のみに、journald の揮発化、root の noatime）
│   ├── usb_storage/          # 既存の USB ストレージの自動マウント
│   ├── docker/               # Docker（データは SD カードの p3、ログのローテーション）
│   ├── sftpgo/               # SFTPGo で USB のディレクトリを LAN に公開する（REST API / WebDAV / Web クライアント）
│   ├── epgstation/           # Mirakurun + EPGStation でテレビ番組を録画する（PX-S1UD、ハードウェアエンコード）
│   ├── plex/                 # Plex Media Server で USB のディレクトリを LAN に配信する
│   ├── freshrss/             # FreshRSS で RSS を集約し、記事を 👍 / 👎 / 🤔 で仕分ける
│   ├── rss_embedding/        # FreshRSS の記事とラベルを取り出し、埋め込みを計算して貯める（スコアリングの土台）
│   ├── article_summary/      # 🤔 を付けた記事の全文を取得し、LLM（Claude の API）で要約する
│   ├── alloy/                # Grafana Alloy でメトリクス（容量・温度・CPU・メモリ・サービスとコンテナの状態）を Grafana Cloud に送る
│   └── time_sync/            # 時刻の同期（systemd-timesyncd）と、起動時に録画系の unit を同期の後にする
└── terraform/
    └── grafana-cloud/        # Grafana Cloud のダッシュボード・アラート・Slack への通知（Terraform）
        ├── versions.tf       # Terraform・Grafana プロバイダのバージョン（.terraform.lock.hcl もコミットする）
        ├── variables.tf      # 認証・秘密情報・アラートのしきい値と継続時間
        ├── terraform.tfvars.example
        ├── dashboard.tf      # フォルダ・ダッシュボード・データソースの参照
        ├── dashboards/
        │   └── raspberry-pi.json.tftpl
        ├── notification.tf   # Slack の通知先・通知ポリシー
        └── alerts.tf         # アラートルール
```

## SD カードを準備する（初回起動前）

ブートパーティション（bootfs）のファイルは `playbooks/prepare_sd.yml` で生成・修正する。手で編集しない。

| ファイル | 扱い |
|---|---|
| `cmdline.txt` | `resize` を取り除くだけ（`root=PARTUUID=...` はイメージごとに異なるため丸ごとは管理しない） |
| `user-data` | inventory から生成（hostname・タイムゾーン・ユーザー・SSH 公開鍵・root の自動拡張の無効化） |
| `network-config` | inventory から生成（wlan0 / eth0 とも DHCP） |
| `meta-data` | inventory から生成（`instance-id`） |

1. 初回のみ: 秘密情報を ansible-vault で作成する（項目は `vault.yml.example` を参照）。`vault.yml` は `.gitignore` 済みで、リポジトリには含めない
   ```sh
   openssl passwd -6   # ログインパスワードのハッシュを生成
   ansible-vault create inventories/home/vault.yml
   ```
2. Raspberry Pi Imager で OS イメージを書き込む（OS カスタマイズは使わない）
3. Mac にマウントされた bootfs に対して実行する
   ```sh
   ansible-playbook playbooks/prepare_sd.yml -e target=rpi-01 --ask-vault-pass
   # bootfs のマウント先が異なる場合: -e bootfs_path=/Volumes/xxx

   # 必ず取り出してから抜く（書き込みが反映されず、起動時に
   # "Unable to read partition as FAT" で止まることがある）。
   # ターミナルのカレントディレクトリが /Volumes/bootfs だと取り出せない
   cd ~ && diskutil eject /Volumes/bootfs
   ```
4. SD カードを取り出して Pi を起動する。初回は DHCP なので mDNS 名（`<hostname>.local`、hostname は host_vars の値）で接続する
   ```sh
   # ホスト鍵は IP ではなくホスト名（HostKeyAlias）で known_hosts に記録する。
   # Ansible は確認プロンプトに答えられないので、初回だけ手で接続して登録する
   ssh-keygen -R rpi-01   # SD カードを作り直した場合は古い鍵を消す
   ssh -o HostKeyAlias=rpi-01 -i ~/.ssh/id_ed25519_rp4 genius@raspberrypi.local true

   # ansible_host（固定IP）に接続できなければ、自動で bootstrap_host（<hostname>.local）に接続する。
   # -e ansible_host=... は固定IP化後の接続先の切り替えを妨げるので使わない
   ansible-playbook playbooks/site.yml --limit rpi-01
   ```

cloud-init が動くのは初回起動の 1 回だけ（`instance-id` で判定）。起動後に bootfs を編集しても反映されないため、bootfs には SSH で接続できるまでに必要な最小限だけを入れ、それ以外は role で設定する。

## 共通の初期設定（roles/common）

全台に共通の設定をする。ほかの role に依存しないため、`site.yml` の Provision play の先頭で実行する（後ろの role が失敗・中断しても適用されるように）。

| 変数 | 既定 | inventory の値 | 内容 |
|---|---|---|---|
| `hostname` | `inventory_hostname` | `host_vars/<host>.yml` | ホスト名 |
| `timezone` | `Etc/UTC` | `Asia/Tokyo`（`group_vars/all.yml`） | タイムゾーン（`timedatectl`） |
| `common_packages` | `[]` | `group_vars/raspberry_pi/main.yml` | apt で入れるパッケージ |

- タイムゾーンは初回起動時にも cloud-init（bootfs の `user-data`）で同じ値を設定する。起動後に変えるときは inventory を変えてこの role を実行する
- コンテナには同じ `timezone` を compose の `TZ` で渡している（`roles/epgstation`・`roles/plex`）。`timezone` を変えたときは、それらの role も実行してコンテナに反映する
- 単独で実行する場合は `--tags common`

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags common
```

## 固定IP（roles/static_ip）

`host_vars/<host>.yml` の `static_ip_interfaces` に書いたインターフェースを固定IPにする。`hosts.yml` の `ansible_host` は、接続に使うインターフェース（`static_ip_connect_interface`、既定は wlan0）の固定IPにしておく。

```yaml
static_ip_interfaces:
  - ifname: wlan0
    address: 192.168.10.55/24
    gateway: 192.168.10.1
    dns: [192.168.10.1]
```

- cloud-init（netplan）が作った接続プロファイルをそのまま変更する。変更は NetworkManager が `/etc/netplan/90-NM-<UUID>.yaml` に書き戻す
- 変更前に NetworkManager の checkpoint を作り、新しいアドレスへの再接続とゲートウェイへの ping が確認できたら確定する。確認できなければ元に戻す（接続が切れた場合は `static_ip_rollback_timeout` 秒後に NetworkManager が自動で戻す）
- `/etc/cloud/cloud.cfg.d/99-disable-network-config.cfg` を置き、cloud-init がネットワーク設定を作り直さないようにする
- 実機専用のため `hardware` タグを付けている（Molecule では `--skip-tags hardware` で除外する）。単独で実行する場合は `--tags static_ip`
- 開発中はモニタとキーボードをつなぎ、ロールバックに失敗した場合に備える

## パーティション構成（roles/sd_partition）

初回起動時の root の自動拡張を無効にしているため、root（p2）はイメージ由来の最小サイズで起動する。この role で p2 を指定サイズまで拡張し、残りを Docker 用（p3）にする。

| パーティション | サイズ | FS | ラベル | マウント先 |
|---|---|---|---|---|
| p1 | Imager の初期値（変更しない） | vfat | bootfs | `/boot/firmware` |
| p2 | `sd_partition_root_size`（既定 `14GiB`） | ext4 | rootfs | `/` |
| p3 | 残り全部 | ext4 | `docker` | `/var/lib/docker`（`defaults,noatime`、fstab に登録） |

- 実行前に次を確認し、満たさなければ何も変更せずに失敗する
  - `/boot/firmware/cmdline.txt` に `resize` が含まれていない
  - パーティションテーブルが MBR（msdos）で、p2 が `/` にマウントされている
  - p2 の後ろに空き領域がある、または p3 が既にある（ない場合は初回起動時に root が自動拡張されたとみなす。SD カードを作り直す）
  - `/var/lib/docker` が空、または既に p3 がマウントされている
- p2 は現在のサイズが指定サイズより小さいときだけ拡張する（縮小はしない）。マウント中のパーティションは `parted -s` では変更できないため、`sfdisk -N 2` で開始位置を変えずにサイズだけ書き換え、`partx` でカーネルに伝えてから `resize2fs` でオンライン拡張する
- p3 のフォーマットは、ファイルシステムがない場合だけ行う（`force` は使わない）
- 新しいパーティションがカーネルに反映されない場合は、1回だけ再起動する
- `--check` では、パーティションテーブルを変更する場合は予定（p2 のサイズと p3 の作成）を表示してそこで止まる
- 実機専用のため `hardware` タグを付けている。単独で実行する場合は `--tags sd_partition`。Docker の導入より前に実行すること

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags sd_partition --check   # 予定を確認
ansible-playbook playbooks/site.yml --limit rpi-01 --tags sd_partition
```

## SD カードの延命（roles/sd_longevity）

SD カードへの書き込みを減らす。実行するタイミングは任意。

| 対象 | 設定 | ファイル |
|---|---|---|
| swap | zram（RAM 上）だけにする。SD 上の swap ファイル（`/var/swap`）は使わない | `/etc/rpi/swap.conf.d/90-sd-longevity.conf`（`Mechanism=zram`） |
| journald | `Storage=volatile`（`/run/log/journal` にだけ書く）、`RuntimeMaxUse` で上限を決める | `/etc/systemd/journald.conf.d/90-sd-longevity.conf` |
| root | マウントオプションに `noatime` を付ける | `/etc/fstab` |

| 変数 | 既定 | 内容 |
|---|---|---|
| `sd_longevity_journald_runtime_max_use` | `50M` | journald のログ（RAM 上）の上限。超えると古いものから消える |
| `sd_longevity_swap_file` | `/var/swap` | rpi-swap の swap ファイル（`swap.conf` の `File::Path` と同じにする） |

- Trixie の swap は rpi-swap（systemd の generator）が管理する。既定の `Mechanism=auto` は zram+file で、**SD 上の `/var/swap` を zram の writeback 先（使われていないページの書き出し先）に使う**。`Mechanism=zram` にすると、rpi-swap が起動時に `/var/swap` を削除する
- 古い swap ファイル（`dphys-swapfile`）が残っていれば削除する
- swap の設定は起動時に反映されるため、swap が zram だけになっていなければ 1 回だけ再起動する
- 実行前に、rpi-swap 以外の swap（fstab の swap エントリなど）がないことを確認する（あれば何も変更せずに失敗する）
- journald は Raspberry Pi OS 同梱の設定（`/usr/lib/systemd/journald.conf.d/40-rpi-volatile-storage.conf`）でも揮発化されているが、上限を変えるため role でも置く。変更したら journald を再起動する（ログは消えない。OS を再起動すると消える）
- root の `noatime` は fstab に書き、現在のマウントにも remount で反映する（`relatime` などの atime 系オプションは外す）
- 最後に、有効な swap が zram だけで writeback 先がないこと、journald が `/var/log/journal` のファイルを開いていないこと、`/` が `noatime` でマウントされていることを確認する
- 再起動を伴うため実機専用（`hardware` タグ）。単独で実行する場合は `--tags sd_longevity`

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags sd_longevity --check   # 予定を確認
ansible-playbook playbooks/site.yml --limit rpi-01 --tags sd_longevity
```

## USB ストレージ（roles/usb_storage）

大きなファイルは既存の外付け USB メモリに置く。既存のデータをそのまま使い、自動マウントの設定（fstab への登録とマウント）だけを行う。**mkfs と chown は行わない。**

`host_vars/<host>.yml` の `usb_storage_devices` に書く（UUID は `lsblk -f` で確認する）。

```yaml
usb_storage_devices:
  - uuid: 96efbf0e-c2e7-4007-b81d-1177c5f73fdc
    fstype: ext4
    path: /mnt/data
  - uuid: a6c04fd5-09d5-4bb7-9d6b-b856611129da
    fstype: ext4
    path: /mnt/share
```

| FS | マウントオプション |
|---|---|
| ext4 | `defaults,noatime`（`usb_storage_ext4_opts`）、passno 2 |
| NTFS | `defaults,noatime` + `uid` / `gid` / `umask`（`usb_storage_ntfs_uid` / `_gid` / `_umask`、既定 `1000` / `1000` / `022`）、passno 0 |

- `UUID=...` でマウントする（`/dev/sdX` の順番には依存しない）
- 全デバイスに `nofail,x-systemd.device-timeout=10s` を付け、USB が未接続でも起動が止まらないようにする
- NTFS はカーネル内蔵の `ntfs3` を使う。使えない場合は `ntfs-3g` をインストールして使う
- 実行前に、UUID のデバイスが接続されていること・ファイルシステムが `fstype` と一致することを確認する（満たさなければ何も変更せずに失敗する）
- デスクトップ（udisks2）が `/media/<user>/...` に自動マウントしている場合は、アンマウントしてから指定のパスにマウントする
- `nofail` によりマウントの失敗に起動時には気づけないため、最後に指定のパスに読み書き可能でマウントされていることを確認し、されていなければ失敗させる。NTFS は dirty フラグ（Windows で安全に取り外さなかった、高速スタートアップなど）が立っていると、マウントに失敗したり読み取り専用になったりする。その場合は Windows で `chkdsk /f` を実行するか、`sudo ntfsfix -d /dev/sdX1` を実行してから再実行する
- `usb_storage_write_user`（既定は `ansible_user`）で書き込めることを確認する。NTFS で書き込めなければ失敗させ、ext4 では `[要確認]` を表示するだけにする
- 単独で実行する場合は `--tags usb_storage`

運用規約:

- NTFS は Docker の bind mount 先に使用しない（Linux の所有者・パーミッションを保持できないため）。Pi 専用のディスクは ext4 にする（下記）
- ext4 の既存ファイルの UID が Pi 上のユーザーと一致しない場合（`[要確認]` が表示される）は、所有者を変更するかどうかを手作業で判断する。role では chown しない

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags usb_storage
```

## Docker（roles/docker）

Docker 公式の apt リポジトリ（`download.docker.com/linux/debian`）から Docker Engine と compose / buildx プラグインをインストールする。データは `/var/lib/docker`（SD カードの p3、`roles/sd_partition`）に置く。

- 実行前に `/var/lib/docker` に `docker_data_device`（既定 `/dev/mmcblk0p3`、ext4）がマウントされていることを確認し、されていなければ何も変更せずに失敗する。`sd_partition` role の後に実行すること
- `/etc/systemd/system/docker.service.d/10-mounts.conf` に `RequiresMountsFor=/var/lib/docker` を置き、起動時に p3 のマウントが完了してから dockerd を起動する
- `/etc/docker/daemon.json` でコンテナのログ（json-file）をローテーションする。変更すると Docker を再起動する（実行中のコンテナも再起動される）。ログ設定はコンテナの作成時に決まるため、既存のコンテナには作り直すまで反映されない

| 変数 | 既定 | 内容 |
|---|---|---|
| `docker_log_max_size` | `10m` | ログファイル1つの最大サイズ |
| `docker_log_max_file` | `3` | 残すログファイルの数 |
| `docker_containerd_snapshotter` | `false` | containerd の image store を使うか |

- Docker 29 以降の新規インストールでは containerd の image store が既定になり、イメージが `/var/lib/containerd`（root パーティション）に置かれる。`docker_containerd_snapshotter: false` でこれを無効にし、イメージも `/var/lib/docker`（p3、storage driver は overlay2）に置く。切り替えると、切り替える前に pull したイメージは見えなくなる
- 最後に `docker info` の Docker Root Dir が `/var/lib/docker` で、その実体が p3 であることを確認する
- `--check` では、Docker が未インストールの場合はインストールの予定を表示してそこで止まる
- 単独で実行する場合は `--tags docker`

運用規約:

- 大きなファイルの bind mount 先は `/mnt/data`（USB の ext4）に限定する。p3 はイメージとコンテナ用で、SD カードの容量は小さい

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags docker
```

## 時刻同期（roles/time_sync）

Raspberry Pi 4 には RTC がないため、起動直後の時刻は前回保存した時刻から始まる（電源を切っていた時間だけ遅れる）。録画は時刻が正確であることが前提なので、NTP サーバーと、起動時に時刻の同期を待つ unit を管理する。

| 対象 | 設定 | ファイル |
|---|---|---|
| systemd-timesyncd | NTP サーバー（`NTP=` / `FallbackNTP=`）、時刻の保存の間隔（`SaveIntervalSec=`） | `/etc/systemd/timesyncd.conf.d/90-time-sync.conf` |
| systemd-time-wait-sync.service | 有効にする（起動時に、同期されるまで `time-sync.target` を待たせる）。待つ上限を `TimeoutStartSec=` で決める | `/etc/systemd/system/systemd-time-wait-sync.service.d/90-time-sync.conf` |
| `time_sync_wait_units` の unit | `Wants=` / `After=time-sync.target` | `/etc/systemd/system/<unit>.d/90-time-sync.conf` |

| 変数 | 既定 | 内容 |
|---|---|---|
| `time_sync_ntp_servers` | `[ntp.nict.jp]` | 使う NTP サーバー |
| `time_sync_fallback_ntp_servers` | `0〜3.debian.pool.ntp.org` | `time_sync_ntp_servers` がすべて使えないときの NTP サーバー（Debian の既定と同じ） |
| `time_sync_save_interval` | `5m` | 時刻を `/var/lib/systemd/timesync/clock`（mtime）に保存する間隔（Raspberry Pi OS の既定と同じ） |
| `time_sync_wait_at_boot` | `true` | 起動時に同期を待つ（`false` なら systemd-time-wait-sync を無効にし、drop-in をすべて削除する） |
| `time_sync_wait_timeout` | `2min` | 同期を待つ上限（`infinity` は不可） |
| `time_sync_wait_units` | `[]` | 同期を待ってから起動する unit。inventory（`group_vars/raspberry_pi`）では、epgstation グループのホストで `docker.service` と `epgstation.service` を指定している |

- 時刻同期のデーモンは、導入済みの systemd-timesyncd をそのまま使う（SNTP。ずれは数十 ms 以内で、録画の用途には十分なため、chrony は使わない）
- NTP サーバーは drop-in に書き、パッケージの `/etc/systemd/timesyncd.conf` は編集しない。変更したら timesyncd を再起動する。DHCP で配られる NTP サーバーは使わない（ネットワークは NetworkManager が管理しており、timesyncd に渡らない）
- `time_sync_ntp_servers` のサーバー（のすべてのアドレス）に応答がなければ、`time_sync_fallback_ntp_servers` に切り替える
- 時刻の保存の間隔は 5 分のままにする。書き込みは clock ファイルの mtime の更新だけなので、SD カードへの影響は小さい。起動直後のずれは主に電源を切っていた時間で決まり、間隔を短くしてもあまり縮まらない。録画系の unit は同期を待ってから起動するため、このずれの影響を受けない
- 起動時の同期待ち: `systemd-time-wait-sync.service` が同期まで終わらず、`time_sync_wait_units` の unit はその後（`time-sync.target` の後）に起動する
  - `epgstation.service`（Mirakurun・DB・EPGStation の compose）を待たせる
  - `docker.service` も待たせる。電源が落ちた後は、`compose down` されずに残ったコンテナ（`restart: unless-stopped`）を、dockerd が `epgstation.service` より先に起動するため。そのため sftpgo・plex・freshrss の起動も同期まで待つ（2026-10-11 の起動では、Docker の起動から同期まで約 7 秒）
  - OnCalendar の timer（`apt-daily.timer` など）は、systemd が自動で `time-sync.target` の後にする
- NTP サーバーにつながらないときは、`time_sync_wait_timeout`（既定 2 分）で待つのをやめる。`systemd-time-wait-sync.service` は failed になり、待っていた unit は同期前の時刻で起動する（起動が止まり続けることはない）
- unit の drop-in は `daemon-reload` だけで反映する（`After=` は起動時にだけ効くため、unit は再起動しない。録画中でも実行できる）。unit がまだなくてもよい。`time_sync_wait_units` から外した unit の drop-in は削除する
- 最後に、timesyncd の NTP サーバーが設定どおりであること、NTP サーバーから応答があること、時刻が同期されていること（`timedatectl show -p NTPSynchronized --value` が `yes`）、使っている NTP サーバーが設定のどれかであることを確認する（応答と同期はそれぞれ最大 1 分待つ）
- 単独で実行する場合は `--tags time_sync`

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags time_sync --check --diff   # 予定を確認
ansible-playbook playbooks/site.yml --limit rpi-01 --tags time_sync
```

確認:

```sh
timedatectl                                   # System clock synchronized: yes / NTP service: active
timedatectl timesync-status                   # Server（使っている NTP サーバー）・Offset（ずれ）
systemctl status systemd-time-wait-sync       # 起動時に同期を待てたか（failed なら上限を超えた）
# 同期と、Mirakurun・DB・EPGStation の起動の順序（起動からの秒数）
journalctl -b -o short-monotonic -u systemd-timesyncd -u systemd-time-wait-sync -u docker -u epgstation
```

## ファイル共有（roles/sftpgo）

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
    virtual_folders:      # 仮想パス: sftpgo_folders の名前
      /recorded: recorded
      /encoded: data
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
- vault を読み込むため、実行には `--ask-vault-pass` が必要。vault は `sftpgo` タグのタスクでだけ読み込むので、`--tags docker` などでは不要
- 単独で実行する場合は `--tags sftpgo`

```sh
openssl passwd -6                                  # パスワードのハッシュを生成
ansible-vault edit inventories/home/vault.yml      # vault_sftpgo_encoder_password_hash などを追加
ansible-playbook playbooks/site.yml --limit rpi-01 --tags sftpgo --ask-vault-pass
```

#### ライブラリの置き場所（`library_dir`）

エンコード済みのファイル（SFTPGo の `/encoded`、Plex のライブラリ）は、録画データ（`/mnt/data/recorded`）とは別のディスクに置く。録画は約 20GB/日、エンコード済みは約 2GB/日で、`/mnt/data` は録画の一時置き場に専念させる（録画は PC が毎日移動する）。`host_vars/rpi-01.yml` の `library_dir`（既定 `/mnt/share/encoded`）に、SFTPGo の `sftpgo_share_dir`・`sftpgo_folders.data` と Plex の `plex_media_dirs` を向けている。

- **外付けストレージを足したら、`usb_storage_devices` に追加して `library_dir` のパスだけを変える。** SFTPGo の仮想パス `/encoded` と、Plex のコンテナ内のパス `/data/encoded` は変わらないので、PC 側の設定も Plex のライブラリ設定も変えない（視聴履歴も残る）
- ライブラリが `/mnt/share` の下にあるため、`genius` の `/share/encoded` からも見える。`genius` は `/share` を全権限で使うので、`/share/encoded` だけ読み取りのみにしている（人が誤って消さない）
- ライブラリのディレクトリは、UID 1000 が書ける所有者で作っておく（role は chown しない）

`/mnt/data/encoded` から移すとき（1 回だけ。Pi に SSH で接続して実行する）:

```sh
sudo install -d -o 1000 -g 1000 -m 0755 /mnt/share/encoded
sudo systemctl stop plex                       # 移動中にスキャンさせない
sudo rsync -a --remove-source-files /mnt/data/encoded/ /mnt/share/encoded/
sudo find /mnt/data/encoded -mindepth 1 -type d -empty -delete
ansible-playbook playbooks/site.yml --limit rpi-01 --tags sftpgo,plex --ask-vault-pass   # Mac で実行
```

- Plex のコンテナ内のパス（`/data/encoded`）は変わらないので、Plex のスキャンで項目は作り直されず、視聴履歴は残る。反映後、`http://192.168.10.55:32400/web` でライブラリが見えること、`genius` で `/share/encoded` のファイルを削除できないことを確認する
- 空き容量は Grafana（`/mnt/share`）で見る。`/mnt/share` には人用の共有も入っているので、ライブラリが増える量（約 2GB/日）を見込んでおく

エンコード用 PC からの使い方（`encoder` ユーザー）。録画データを取得したら削除し（移動）、エンコードしたファイルを `/encoded` に追加する:

```sh
B=http://192.168.10.55:8080

# トークン（20 分有効）を取得する
T=$(curl -s -u encoder:PASSWORD $B/api/v2/user/token | jq -r .access_token)

# 録画データの一覧
curl -s -H "Authorization: Bearer $T" "$B/api/v2/user/dirs?path=/recorded" | jq

# 取得（Range に対応するので -C - で再開できる）→ サイズを確かめてから削除する
curl -H "Authorization: Bearer $T" -o xxx.m2ts "$B/api/v2/user/files?path=/recorded/xxx.m2ts"
curl -X DELETE -H "Authorization: Bearer $T" "$B/api/v2/user/files?path=/recorded/xxx.m2ts"

# エンコードしたファイルのアップロード（本文をそのまま送る。mkdir_parents でディレクトリも作る。同じ名前のファイルがあれば失敗する）
curl -H "Authorization: Bearer $T" --data-binary @xxx.mp4 "$B/api/v2/user/files/upload?path=/encoded/カネオくん/xxx.mp4&mkdir_parents=true"
```

- **録画中のファイルは取得・削除しない。** SFTPGo からは EPGStation が書き込み中かどうかを区別できない（取得すると途中までのファイルになり、削除すると録画が失われる）。PC 側で EPGStation の API（`GET http://192.168.10.55:8888/api/recording`）を見て、録画中のファイルを除外する
- SFTPGo で削除した録画は、EPGStation の録画一覧にファイルのない録画として残る（許容している）
- `/encoded` には上書き・削除の権限がない（どのユーザーにもない。`genius` の `/share/encoded` も読み取りのみ）。誤ってアップロードしたファイルは Pi 上で消す

- API の仕様: `http://192.168.10.55:8080/openapi/`（Swagger UI）
- ブラウザ: `http://192.168.10.55:8080/`（Web クライアント）
- WebDAV: `http://192.168.10.55:10080/`（Finder の「サーバへ接続」など）
- `encoder` ユーザーでは、`/` に `recorded`（`/mnt/data/recorded`）と `encoded`（ライブラリ。`rpi-01` では `/mnt/share/encoded`）が表示される。`genius` ユーザーでは、`/` に `data`（ライブラリ）と `share`（`/mnt/share`）が表示される。Windows のエクスプローラーは HTTP の WebDAV で Basic 認証を使わない（既定の設定）ため、WinSCP（プロトコルに WebDAV を選ぶ）や rclone、ブラウザの Web クライアントを使う

### 録画データを PC へコピーする（scripts/Copy-Recordings.ps1）

SFTPGo の REST API から `SFTPGO_REMOTE_DIR`（既定 `/data`）を再帰的にたどり、ファイルを `RECORDINGS_DEST_DIR` へコピーする（ディレクトリ構成は保つ）。Windows PowerShell 5.1 と PowerShell 7 で動く。既定では取得元は読み取りだけで、削除・変更はしない。`-DeleteAfterCopy` を付けると、コピーできたファイルを取得元から削除する（移動）。

| 環境変数 | 必須 | 内容 |
|---|---|---|
| `SFTPGO_BASE_URL` | ○ | 例: `http://192.168.10.55:8080` |
| `SFTPGO_USER` / `SFTPGO_PASSWORD` | ○ | SFTPGo のユーザー（`genius` など。`-DeleteAfterCopy` では取得元に `delete` 権限のある `encoder`） |
| `RECORDINGS_DEST_DIR` | ○ | コピー先のフォルダ |
| `EPGSTATION_BASE_URL` | ○ | 録画中の確認先。例: `http://192.168.10.55:8888`（`-SkipRecordingCheck` を付けるなら不要） |
| `SFTPGO_REMOTE_DIR` | | コピー元（既定 `/data`。`encoder` で録画を移動するなら `/recorded`） |
| `COPY_RECORDINGS_DATA_DIR` | | ログとメトリクスのフォルダ（既定 `%ProgramData%\CopyRecordings`。「実行結果を Grafana Cloud に送る」を参照） |

```powershell
Copy-Item .env.ps1.example .env.ps1     # 値を書く（.env.ps1 は Git 管理外）
.\scripts\Copy-Recordings.ps1

# 録画を PC へ移動する（.env.ps1 で SFTPGO_USER = 'encoder'、SFTPGO_REMOTE_DIR = '/recorded' にする）
.\scripts\Copy-Recordings.ps1 -DeleteAfterCopy -WhatIf   # コピー・削除するファイルを表示するだけ
.\scripts\Copy-Recordings.ps1 -DeleteAfterCopy
```

- コピーの前に EPGStation の API（`GET /api/recording`）で録画中でないことを確認する。録画中、または API に接続できない場合は、何もコピーせずに終了コード 1 で終わる（録画中のファイルを取り込まないため）。確認を省くには `-SkipRecordingCheck` を付ける
- 環境変数は、リポジトリ直下に `.env.ps1` があれば先に読み込む。シェルに設定済みの環境変数だけでも動く。値をスクリプトやリポジトリに書かない
- 同名で同じサイズのファイルはスキップするので、再実行しても重複してコピーしない
- 途中のファイルは各フォルダの `.download.part` に書き、完了後にリネームする（中断しても不完全なファイルが元の名前で残らない。`.download.part` は次回上書きする）。`[字]` のような括弧を含む録画名も扱える
- 名前が `.sftpgo-upload.` で始まるファイル（アップロード途中の一時ファイル）はコピーも削除もしない
- コピー、スキップ、削除、失敗の件数を表示する。失敗（認証エラー、環境変数の不足を含む）があれば終了コードは 1

`-ShortenNames`（保存するファイル名の先頭の日時を短くする）:

- `2026年10月13日21時25分00秒-番組名.m2ts` を `20261013-番組名.m2ts` として保存する（時刻は捨てる）。スキップの判定も短い名前で行うので、再実行しても二重にコピーしない
- 同じ日に同じ番組名で、サイズの違うファイルが既にあるときは、上書きを避けて元の長い名前のまま保存する
- すでに長い名前でコピーしたファイルは、短い名前で改めてコピーされる。使い始める前に決める
- 使うには、`windows\tasks\tasks.psd1` の `CopyRecordings` の `Arguments` に `'-ShortenNames'` を足して `Register-Tasks.ps1` を実行する

`-DeleteAfterCopy`（コピーしたファイルを取得元から削除する）:

- 1 ファイルずつ、ローカルへの書き出し（ディスクへのフラッシュ）・サイズの確認・リネームが済んでから、SFTPGo の API（`DELETE /api/v2/user/files`）で削除する。コピーに失敗したファイルは削除しない
- コピー済み（同名・同サイズでスキップした）ファイルも削除する。スイッチなしでコピーしたファイルも、次に付けて実行すれば消える
- **削除のたびに EPGStation の録画中を確認し直す。** 途中で録画が始まった、または API に接続できない場合は、残りのファイルはコピーだけして削除しない（終了コード 1。録画が終わってから再実行すれば、スキップして削除する）
- `-SkipRecordingCheck` とは同時に指定できない
- ディレクトリは削除しない（空になっても残す）。サブディレクトリ（`/recorded/backup` など）の中のファイルもコピー・削除の対象になる
- 削除に失敗したファイルは失敗に数える（ローカルのコピーは残るので、再実行すればスキップして削除する）
- `-WhatIf` を付けると何も変更せず、コピー・削除するファイルを表示する。`-Confirm` で 1 件ずつ確認もできる
- SFTPGo で削除した録画は、EPGStation の録画一覧にファイルのない録画として残る（上記のとおり許容している）

運用規約:

- 公開するディレクトリは USB の ext4 配下の必要なものに限定する
- 認証を必須にする（匿名アクセスを許可しない）。`sftpgo_allowed_networks` で LAN に限定する
- 削除・上書きの権限（`delete` / `overwrite` / `rename`）は必要なユーザーにだけ与える。API からの削除は取り消せない
- Pi 上の処理（エンコードなど）と API が同じディレクトリに同時に書き込む場合は、書き込み先を分ける（例: API は `uploads/` に書く）

### 実行結果を Grafana Cloud に送る（scripts/Install-Alloy.ps1）

`Copy-Recordings.ps1` はログとメトリクスのファイルを書き出し、Windows に入れた Grafana Alloy が Grafana Cloud（Loki・Prometheus）に送る。ダッシュボード・アラート（Terraform）は Mac 側で管理する。

```
Copy-Recordings.ps1（タスクスケジューラ / SYSTEM）
  ├─ <データフォルダ>\logs\copy-YYYYMMDD.log           → Alloy (loki.source.file)       → Loki
  └─ <データフォルダ>\metrics\copy_recordings.prom     → Alloy (prometheus.exporter.windows の textfile) → Prometheus
```

データフォルダは `COPY_RECORDINGS_DATA_DIR`（既定 `%ProgramData%\CopyRecordings`）。`-WhatIf` では何も書かない。

**ログ**（`logs\copy-YYYYMMDD.log`、30 日より古いものは実行時に削除）: 1 行が `<ISO 8601 の時刻> <INFO|WARN|ERROR> <メッセージ>`。Loki のラベルは `job="copy-recordings"`・`host`・`level`（ログの時刻をそのまま Loki の時刻にする）。

**メトリクス**（`metrics\copy_recordings.prom`、実行の最後に毎回上書き。`job="copy-recordings"`・`instance=<PC 名>`）:

| メトリクス | 内容 |
|---|---|
| `copy_recordings_last_run_timestamp_seconds` | 直近の実行が終わった時刻（Unix 秒）。**未実行の検知に使う** |
| `copy_recordings_last_success_timestamp_seconds` | 直近の成功（終了コード 0）の時刻。失敗・録画中でスキップした実行では更新せず引き継ぐ。成功したことがなければ 0 |
| `copy_recordings_last_success` | 直近の実行が成功なら 1、そうでなければ 0 |
| `copy_recordings_files{result}` | 直近の実行の件数（`copied` / `skipped` / `deleted` / `failed`） |
| `copy_recordings_bytes_copied` | 直近の実行でコピーしたバイト数 |
| `copy_recordings_duration_seconds` | 直近の実行にかかった秒数 |
| `copy_recordings_exit_reason{reason}` | 終わり方。該当する 1 つが 1、ほかは 0 |
| `windows_textfile_mtime_seconds` / `windows_textfile_scrape_error` | `.prom` の更新時刻・読み込みエラー（exporter が付ける） |

`reason` の値: `ok`（成功）/ `recording`（録画中でコピーしなかった。異常ではない）/ `config`（環境変数の不足など）/ `epgstation`（EPGStation に接続できない）/ `auth`（SFTPGo の認証エラー）/ `failed`（失敗したファイルがある）/ `delete_stopped`（録画が始まったので削除を止めた）。タスクスケジューラの再試行（10 分おき、3 回）で、`recording` の後に `ok` になることがある。

Alloy の導入（初回だけ。管理者権限の PowerShell で）:

1. Grafana Cloud の Cloud access policies で、Realm をスタック、スコープを **metrics:write と logs:write だけ**にしたポリシーを作り、トークンを発行する（Pi 用や Terraform 用のトークンとは分ける）
2. grafana.com の My Account → スタック → Prometheus と Loki の「Details」で、URL と Username / Instance ID（数字）を確認する
3. `.env.ps1` に `GRAFANA_CLOUD_*` を書く（`.env.ps1.example` を参照。`.env.ps1` は Git 管理外）
4. 実行する

```powershell
.\scripts\Install-Alloy.ps1
```

- `<データフォルダ>\alloy\config.alloy`（`windows\alloy\config.alloy.tmpl` から作る）と `<データフォルダ>\alloy\grafana-cloud-token` を書く。このフォルダは SYSTEM と Administrators だけが読める
- Alloy が未導入なら、GitHub の公式リリース（既定 `1.20.1`。Pi と同じ）をダウンロードし、`SHA256SUMS` で検証してからサイレントインストールする（サービス `Alloy`、LocalSystem、匿名の利用統計は無効）。導入済みなら設定を書き直してサービスを再起動するだけで、バージョンは変えない
- `alloy validate` で設定を検証し、Grafana Cloud への送信が始まるのを確認する（2 分待って 401 などで送れなければ失敗にする）
- 何度実行してもよい（トークンや URL を変えたときも再実行する）
- 送信されたか確認するには、Grafana Cloud の Explore で `{job="copy-recordings"}`（Loki・Prometheus）を指定する。`copy_recordings_*` は、`Copy-Recordings.ps1` を 1 回実行してから約 1 分後に見える

#### タスクスケジューラへの登録（scripts/Register-Tasks.ps1）

`\MyTasks\CopyRecordings`（毎日 3:00 に起こしてコピー）と `\MyTasks\SleepAfterCopy`（スリープ専用）を、設定ファイルの内容どおりに登録する。SYSTEM で実行するので、データフォルダの既定は `C:\ProgramData\CopyRecordings`。

1. `windows\tasks\tasks.psd1.example` を `tasks.psd1` にコピーして編集する（Git 管理外。引数・時刻・復帰イベントのトリガー・制限時間などを、コメントを見ながら変える。スクリプトのパスは書かなくてよい）
2. 管理者権限の PowerShell で、まず `.\scripts\Register-Tasks.ps1 -WhatIf`（何も変えず、登録されるタスクと現在との差分だけ表示する）
3. 問題なければ `.\scripts\Register-Tasks.ps1`

- **何度実行しても同じ結果になる。** 設定ファイルから完成形のタスクを組み立てて、登録済みのタスクと比べる。同じなら何もせず（`[unchanged]`）、違えば差分を表示して置き換える（`[update]`）、なければ作る（`[create]`）。設定ファイルが唯一の定義なので、変えたいときは設定ファイルを直して再実行する（スイッチを消せば、タスクからも消える）
- 設定ファイルにないタスクは触らない（削除もしない）。登録済みのタスクを置き換えるので、タスクスケジューラの画面で手で変えた設定は戻る（無効にしたタスクも有効に戻る）。実行中のタスクは止めない
- 2 回続けて実行して `[unchanged]` になれば、登録は設定ファイルと一致している。`-TaskPath '\MyTasksTest\'` を付けると、別のフォルダに試しに登録できる
- 運用: スクリプトが `.env.ps1`（リポジトリ直下）を読むので、SYSTEM で実行するならそのファイルを SYSTEM が読めるようにしておく（ユーザーのフォルダ配下に置かない）
- ログとメトリクスの出力先は、スクリプトと Alloy の設定（`DATA_DIR`）で同じにする。`COPY_RECORDINGS_DATA_DIR` を変えたら `Install-Alloy.ps1` も再実行する

#### 実行後にスリープへ戻す（`-SleepAfter` / scripts/Sleep-Computer.ps1）

`WakeToRun` で 3:00 に起こした PC を、終わったらスリープに戻す。`Copy-Recordings.ps1` 自身がスリープすると、スリープ中はプロセスが止まったままになり、次の 3:00 に前回のタスクがまだ実行中とみなされて起動しない。そのため、スリープ専用のタスク `\MyTasks\SleepAfterCopy` を別に登録し、`-SleepAfter` を付けると実行の最後にそのタスクを起動する。

設定ファイル（`tasks.psd1`）で、`SleepAfterCopy` を（トリガーなしで）登録し、`CopyRecordings` の `Arguments` に `'-SleepAfter'` を入れる。変えたら `.\scripts\Register-Tasks.ps1` を再実行する。

- スリープするのは、**直近の復帰がタイマー（RTC のアラーム）によるもの**のとき（システムログの Power-Troubleshooter ID 1 の「スリープ状態の解除元」が `Wake Alarm` または `Timer`、または `MyTasks\CopyRecordings` タスクの名前を含む。8 時間以内）だけ。すでに起きていた PC や、自分で起こした PC（電源ボタン・キーボード・Wi-Fi など）はそのままにする。タスク以外のタイマーで起きた場合も同じ扱いになる
- 起こしたタスクの後でも、Alloy が最後のログとメトリクスを送れるよう、既定で 120 秒待ってからスリープする（`-DelaySeconds`）
- キーボード・マウスの入力が `-MinIdleMinutes`（既定 10）以内なら、スリープしない（リモートデスクトップなど入力時刻が取れるセッションだけ。コンソールのセッションでは取れないことが多く、3:00 に起こされた後で使い始めた場合はスリープすることがある）
- 録画中でスキップした実行（`reason="recording"`）では起動しない。タスクの再試行（10 分おき）が走るため。再試行が尽きた場合は起きたままになる（Windows 既定のスリープ設定に任せる）
- 判定とスリープの結果は、同じログに `sleep:` 付きの行で残る（`Started as ...` → `Not sleeping: ...` / `Going to sleep`）。`Started as ...` の行すら出ないときは、タスクが起動していない（タスクの「前回の実行結果」を見る）。途中で失敗したときは `Failed at line N: ...` が出る
- 動作確認: `.\scripts\Sleep-Computer.ps1 -WhatIf`（待たず、スリープもしない）

#### 復帰イベントでも起動する（取りこぼし対策）

毎日 3:00 のトリガー（`WakeToRun` + `StartWhenAvailable`）だけだと、PC は復帰したのにタスクが起動しない夜がある（2026-11-05 と 11-09 に発生。「復帰したが取りこぼしの実行が働かない」ように見える。原因は未特定）。復帰の 2 分後にも起動するトリガーを足しておく。タイマー（`ACPI Wake Alarm`）で起きたときだけ動くので、電源ボタンなどで起こしたときは動かない。取りこぼし起動と重なっても `MultipleInstances = IgnoreNew` で二重実行されず、同名・同サイズはスキップするので、2 回走っても害はない。

設定ファイル（`tasks.psd1`）の `CopyRecordings` の `Triggers` に、次の 1 行を足して `.\scripts\Register-Tasks.ps1` を再実行する（`tasks.psd1.example` はこの形。毎日のトリガーはそのまま残る。再実行しても、トリガーは増えない）。外すときは、この行を消して再実行する。

```powershell
@{ Type = 'WakeEvent'; WakeSource = 'ACPI Wake Alarm'; Delay = 'PT2M' }
```

確認（管理者権限の PowerShell で）: `[update]` の差分に `trigger=Event` が出ること。登録後は、次で `CalendarTrigger` と `EventTrigger` の 2 つがあること。

```powershell
([xml](Export-ScheduledTask -TaskPath '\MyTasks\' -TaskName 'CopyRecordings')).Task.Triggers.ChildNodes.Name
```

- 起動の記録は、タスクスケジューラの履歴で確認する（`wevtutil set-log Microsoft-Windows-TaskScheduler/Operational /enabled:true` で有効にする。既定は無効）。`Microsoft-Windows-TaskScheduler/Operational` の ID 129（起動）・114（取りこぼしの起動）を見る
- 復帰元の文言（`WakeSourceText`）は、この PC では `ACPI Wake Alarm`。別の PC では違うことがある（`Get-WinEvent` で Power-Troubleshooter ID 1 の `WakeSourceText` を確かめて、設定ファイルの `WakeSource` を合わせる）

#### 録画をエンコードキューに登録する（scripts/Add-EncodeTasks.ps1）

録画フォルダ（既定 `E:\RaspberryPi_recorded`）の `*.m2ts` を、ファイル名に含まれるキーで選んだプロファイルで Amatsukaze（`AmatsukazeAddTask.exe`）に登録する。キーに合わないファイルはスキップ（ログに警告）。登録済みのファイルは `<データ>\submitted.txt`（既定 `%ProgramData%\EncodeRecordings`）に名前とサイズを記録し、再実行しても二重に登録しない（`--no-move` で元ファイルが残るため）。

1. `windows\amatsukaze\encode-profiles.csv.example` を `encode-profiles.csv` にコピーし、`キー,プロファイル名` を 1 行ずつ書く（UTF-8。Git 管理外）。上の行が優先。`#` で始まる行は無視
2. `.env.ps1` に `ENCODE_OUTPUT_DIR`（エンコード済みの保存先）を書く（`.env.ps1.example` 参照。日本語を含むなら `.env.ps1` を **BOM 付き UTF-8** で保存する）
3. 動作確認: `.\scripts\Add-EncodeTasks.ps1 -WhatIf`（登録せず、どのファイルがどのプロファイルになるかだけ表示。ログも書かない）
4. コピーの直後に自動で登録し、エンコードが終わってからスリープさせる（下記）

設定ファイル（`tasks.psd1`）を次のようにして、`.\scripts\Register-Tasks.ps1` を再実行する（`tasks.psd1.example` はこの形）。

- `CopyRecordings` の `Arguments` に `'-EncodeAfter'`: コピーのあと、スリープ用タスクを起動する前に `Add-EncodeTasks.ps1` を実行する
- `SleepAfterCopy` の `Arguments` に `'-WaitForEncode'`: Amatsukaze のキューが空になるまでスリープしない
- `SleepAfterCopy` の `ExecutionTimeLimitHours` を 14 にする: 1 時間のままだと、エンコード待ちの途中でタスクが止められる（`-MaxEncodeWaitHours` の既定 12 より長くする）

流れ: `CopyRecordings`（コピー）→ `Add-EncodeTasks.ps1`（キューへ登録）→ `SleepAfterCopy` を起動 → エンコードが終わるまで待つ → スリープ。

- `-EncodeAfter` は、コピーの処理が終わったとき（`ok` / `failed` / `delete_stopped`）だけ実行する。録画中・設定や認証のエラーでは実行しない。結果はコピーのログに 1 行出るだけで、終了コードやメトリクスは変わらない。登録の詳細は `encode-YYYYMMDD.log`
- `-WaitForEncode` は、`<AMATSUKAZE_DIR>\data\Queue.xml` に状態が `Queue` / `Encoding` の項目がなく、`AmatsukazeCLI.exe` も動いていない状態が 60 秒おきに 2 回続くまで待つ。待っているあいだは Windows に自動スリープしないよう要求する。`-MaxEncodeWaitHours`（既定 12）を過ぎたら、スリープせずに起きたままにする（エンコードを途中で止めない）。待ちの経過は `copy-YYYYMMDD.log` の `sleep:` の行に出る
- `SleepAfterCopy` の `Arguments` に `'-UploadAfterEncode'` を足すと、エンコードが終わったあと（スリープの前）に、エンコード済みのファイルを Pi のライブラリへアップロードする（次の節）
- **Amatsukaze 自身の「終了後の動作」（スリープ）は「何もしない」にする。** 有効だと、キューが空になった 45 秒後に Amatsukaze がスリープさせ、待機中の `SleepAfterCopy` が凍る（2026-11-14 に発生）。凍ったタスクは次の復帰（手動でも）で再開する。そのため、スリープの直前にもう一度、直近の復帰が **タイマーによるものか** を確かめ、手で起こした PC（電源ボタンなど）ならスリープしない（`sleep: Not sleeping: the PC was woken by something other than a timer while waiting` がログに出る）。スリープは `Sleep-Computer.ps1` に任せる
- **Amatsukaze のサーバーはログイン中のセッションで動いている**（`AmatsukazeGUI.exe -l server`。サービスではない）。サインアウトや再起動のあとは、起動し直さないと登録に失敗する。スリープからの復帰では、ログイン状態（ロック画面）が残るので問題ない
- 単体で毎日実行したいときは、`Add-EncodeTasks.ps1` を実行するタスクを別に登録する（`-WakeToRun` は、起こしたい場合だけ付ける）

- ログは `<データ>\logs\encode-YYYYMMDD.log`（30 日で削除）。終了コードは、設定の誤りか登録に失敗したファイルがあれば 1、キーに合わないファイルのスキップだけなら 0
- Amatsukaze のサーバー（既定 `localhost:32768`）が起動していないと登録に失敗する。そのファイルは記録されず、次の実行でやり直す
- プロファイル名は Amatsukaze 側の名前と完全に一致させる（大文字小文字も）

#### エンコード済みを Pi のライブラリへアップロードする（scripts/Upload-Encoded.ps1）

`ENCODE_OUTPUT_DIR` の `*.mp4` / `*.mkv`（`UPLOAD_EXTENSIONS`）を、SFTPGo の REST API で Pi の `/encoded`（`SFTPGO_UPLOAD_DIR`。ライブラリの置き場所は「ライブラリの置き場所」を参照）にアップロードする。ディレクトリ構成は保つ。Pi のライブラリは Plex が配信し、視聴済みは Pi が削除する（`roles/plex_cleanup`）ので、**PC のマスターは残る**。

| 環境変数 | 必須 | 内容 |
|---|---|---|
| `SFTPGO_BASE_URL` / `SFTPGO_USER` / `SFTPGO_PASSWORD` | ○ | `Copy-Recordings.ps1` と同じ。ユーザーは `/encoded` に `upload` と `create_dirs` が必要（`encoder`） |
| `ENCODE_OUTPUT_DIR` | ○ | `Add-EncodeTasks.ps1` と同じ（エンコード済みの保存先） |
| `SFTPGO_UPLOAD_DIR` | | アップロード先（既定 `/encoded`） |
| `UPLOAD_EXTENSIONS` | | 対象の拡張子（カンマ区切り、既定 `.mp4,.mkv`） |
| `UPLOAD_ENCODED_DATA_DIR` | | ログと台帳のフォルダ（既定 `%ProgramData%\UploadEncoded`） |

```powershell
.\scripts\Upload-Encoded.ps1 -WhatIf   # アップロードするファイルを表示するだけ（何も書かない）
.\scripts\Upload-Encoded.ps1
```

- **アップロード済みの台帳**（`<データ>\uploaded.txt`、`相対パス|サイズ`）を PC 側に持つ。台帳にあるファイルは、Pi から消えても二度とアップロードしない（Pi が視聴済みを消すので、Pi の中身では判断できない）。もう一度上げたいファイルは、その行を消す
- アップロード後に Pi の一覧で名前とサイズを確かめてから、台帳に記録する。失敗したファイルは記録せず、次の実行でやり直す。Pi にすでに同じ名前・同じサイズのファイルがあれば、アップロードせずに記録する。同じ名前で違うサイズなら、上書きせずに失敗にする（`encoder` に上書きの権限はない）
- 更新から `-MinAgeMinutes`（既定 10）以内のファイルは、エンコード中かもしれないので次の実行に回す。`Sleep-Computer.ps1 -UploadAfterEncode` は、キューが空になってから実行するので `0` を渡す
- ログは `<データ>\logs\upload-YYYYMMDD.log`（30 日で削除）。終了コードは、設定・認証のエラーか失敗したファイルがあれば 1。メトリクスは出していない（失敗はログで確認する）
- 録画のあと自動で上げるには、`tasks.psd1` の `SleepAfterCopy` の `Arguments` を `@('-WaitForEncode', '-UploadAfterEncode')` にして `.\scripts\Register-Tasks.ps1` を再実行する。流れは `CopyRecordings` → `Add-EncodeTasks.ps1` → `SleepAfterCopy` → エンコード完了 → アップロード → スリープ。タイマーで起こした PC だけで動く（手で起こした PC では、エンコードの待ちもアップロードもしない）。アップロードの結果は `copy-YYYYMMDD.log` の `sleep:` の行（`upload:` 付き）に 1 行出る。スリープの判定には影響しない
- 単体でも実行できる（タスクを別に登録する場合は、`ENCODE_OUTPUT_DIR` を使うので `Add-EncodeTasks.ps1` と同じ PC で実行する）

## 録画サーバー（roles/epgstation）

[docker-mirakurun-epgstation](https://github.com/l3tnun/docker-mirakurun-epgstation) をもとに、[Mirakurun](https://github.com/Chinachu/Mirakurun)（チューナーの管理）+ MariaDB + [EPGStation](https://github.com/l3tnun/EPGStation)（予約・録画・エンコード・視聴）を Docker で動かす。`epgstation` グループのホスト（`hosts.yml`）だけに適用する。upstream の `setup.sh` は使わず、compose.yml と設定ファイルを role のテンプレートから生成する。

| 機器 | 内容 |
|---|---|
| チューナー | PX-S1UD V2.0（地上デジタル専用・1 チューナー）。カーネル標準の DVB ドライバ（`smsusb`）で `/dev/dvb/adapter0` になる |
| カードリーダー | USB の CCID（GemPC Twin など）。B-CAS カードはコンテナ内の pcscd で読む |
| エンコーダ | Pi 4 のハードウェアエンコーダ（`h264_v4l2m2m`、`/dev/video10`〜`12`） |

| 構成 | 内容 |
|---|---|
| `/opt/epgstation/compose.yml` | docker compose の定義（DB のパスワードを含むため `root` の `0600`） |
| `/opt/epgstation/build/` | EPGStation のイメージの Dockerfile と `ffmpeg-hls`（Pi 上でビルドする） |
| `/opt/epgstation/mirakurun/` | Mirakurun の `tuners.yml` / `channels.yml` / `server.yml` |
| `/opt/epgstation/epgstation/` | EPGStation の `config.yml`（`root:<gid>` の `0640`）/ `enc.js` / ログの設定 |
| `/etc/systemd/system/epgstation.service` | `docker compose up` / `down` を行う。`RequiresMountsFor` で USB のマウントを待つ |
| `epgstation_recorded_dir`（既定 `/mnt/data/recorded`） | 録画データ（EPGStation の `/app/recorded`） |
| `epgstation_data_dir`（既定 `/mnt/data/epgstation`） | 予約情報・HLS の一時ファイル（`data`）、サムネイル（`thumbnail`）、ドロップログ（`drop`） |
| `epgstation_mirakurun_data_dir`（既定 `/mnt/data/mirakurun`） | Mirakurun の EPG・チャンネルのキャッシュ |
| Docker の volume `epgstation_db` | MariaDB のデータ（p3） |
| Docker の volume `epgstation_mirakurun-opt` | Mirakurun が初回の起動時にビルドする B25 デコーダ（`arib-b25-stream-test`） |
| `/lib/firmware/isdbt_rio.inp` | PX-S1UD のファームウェア |

| 変数 | 既定 | 内容 |
|---|---|---|
| `epgstation_mirakurun_image` | `chinachu/mirakurun:4.1.5` | Mirakurun のイメージ（バージョンを固定する） |
| `epgstation_mariadb_image` | `mariadb:10.11.19` | MariaDB のイメージ |
| `epgstation_base_image` | `l3tnun/epgstation:v2.10.0-debian` | EPGStation のイメージ（ffmpeg を追加してビルドする） |
| `epgstation_recorded_dir` | `/mnt/data/recorded` | 録画データ（USB の ext4 上） |
| `epgstation_encoded_dir` | `""` | エンコード後のファイルの置き場所。空なら録画データと同じ |
| `epgstation_data_dir` | `/mnt/data/epgstation` | EPGStation のデータ |
| `epgstation_mirakurun_data_dir` | `/mnt/data/mirakurun` | Mirakurun のデータ |
| `epgstation_uid` / `epgstation_gid` | `1000` / `1000` | EPGStation の UID / GID（録画ファイルの所有者） |
| `epgstation_http_port` | `8888` | EPGStation（`0` で無効） |
| `epgstation_mirakurun_port` | `40772` | Mirakurun（`0` で無効） |
| `epgstation_db_password` | `vault_epgstation_db_password` | MariaDB の epgstation ユーザーのパスワード（8 文字以上） |
| `epgstation_tuners` | PX-S1UD（adapter 0） | チューナーの一覧（`name` / `types` / `adapter`） |
| `epgstation_channels` | `[]` | チャンネルの一覧。空ならチャンネルスキャンの結果をそのまま使う |
| `epgstation_require_card_reader` | `true` | カードリーダーがなければ失敗させる |
| `epgstation_encode_height` | `720` | エンコード後の高さ |
| `epgstation_encode_video_bitrate` / `_audio_bitrate` | `3000k` / `192k` | エンコード後のビットレート |

- 実行前に次を確認する（満たさなければ何も変更せずに失敗する）
  - `docker compose` が使える
  - チューナー（`/dev/dvb/adapter<N>/frontend0`）、ハードウェアエンコーダ（`/dev/video10`〜`12`）、カードリーダー（USB の interface class `0x0b`）がある
  - 録画データ・データのディレクトリの親が USB の ext4（`/` 以外のマウント）上にある
  - 録画データのディレクトリが既にある場合は、UID `epgstation_uid` が書き込める（chown はしない。書き込めなければ手作業で所有者を変更する）
- ホストの pcscd は止めてマスクする。B-CAS カードはコンテナ内の pcscd で読む（ホストとコンテナでカードリーダーを取り合わないようにするため）。ホストの pcscd（Trixie の pcsc-lite 2.x）はコンテナの libpcsclite（Bookworm の 1.9.9）とプロトコルのバージョンが違うので、ホストの pcscd をコンテナと共有することもできない。そのため、ホストに `pcscd` / `libccid` / `pcsc-tools` などは入れない
- PX-S1UD のファームウェアがなければ、PLEX のドライバ（zip）から取り出して `/lib/firmware` に置き、1 回だけ再起動して読み込ませる（zip とファームウェアはチェックサムで確認する）。`modprobe -r smsusb` でドライバを外すと、カーネルの警告が出た後にチューナーが USB のエラーで切断されることがあったため、読み込み直しは行わない
- チューナーは `/dev/dvb` の bind mount でコンテナに渡す。チューナーを挿し直した場合や USB のエラーで再認識された場合は、`/dev/dvb` が作り直されてコンテナから見えなくなるので、`sudo systemctl restart epgstation` を実行する（カードリーダーは挿し直してもそのまま使える）
- EPGStation のイメージには、Debian の ffmpeg（`h264_v4l2m2m` を含む）を追加してビルドする（upstream のように ffmpeg をソースからビルドすると、Pi では時間がかかるため）。Dockerfile か `ffmpeg-hls` が変わるとイメージのタグが変わり、ビルドし直す。古いイメージは `docker image prune` で消す
- エンコード（`enc.js`）は `h264_v4l2m2m` で mp4（1280x720、正方形の画素）にする。MPEG-2 のデコードとインターレース解除は CPU で行う（実測で 0.8〜1 倍速。1 時間の番組に 1 時間強かかる）。字幕は mp4 に入れない
- エンコード・配信の音声は主音声（`0:a:0`）だけにする。放送の 2 本目以降の音声は途中で途切れることがあり、すべて指定すると ffmpeg がその音声を待ち続けて終わらない（SIGTERM でも止まらない）。二か国語放送（デュアルモノ）は、主音声を左右に分けて 2 本にする
- 配信は次の 2 つだけにする（libx264 / libvpx のソフトウェアエンコードは Pi 4 では間に合わない）
  - ライブ: m2ts（720p、無変換）と HLS（720p、480p）
  - 録画: HLS（720p、480p）
- `h264_v4l2m2m` は SPS/PPS を最初の 1 回しか出力しないため、そのまま HLS に分割すると 2 つ目以降のセグメントを単独で再生できない（途中からの再生やライブ視聴ができない）。HLS の配信は `ffmpeg-hls` を通す。`ffmpeg-hls` はエンコード結果を mpegts で別の ffmpeg に渡し、`-bsf:v dump_extra` でキーフレームごとに SPS/PPS を付け直してから分割する
- ログはファイルに書かず、標準出力（Docker の json-file、daemon.json でローテーション）に出す
- 設定ファイル・compose.yml を変更すると `epgstation.service` を再起動する。**録画中・配信中のものは止まる**ので、録画のない時間に実行する
- 最後に、コンテナが 3 つとも起動していること、Mirakurun のチューナーが使えること、コンテナ内で B-CAS カードを読めること、EPGStation の UID でハードウェアエンコーダを使えること、EPGStation の API が応答することを確認する
- vault を読み込むため、実行には `--ask-vault-pass` が必要。チューナー・カードリーダーの実機が必要なため `hardware` タグを付けている。単独で実行する場合は `--tags epgstation`

```sh
ansible-vault edit inventories/home/vault.yml      # vault_epgstation_db_password を追加
ansible-playbook playbooks/site.yml --limit rpi-01 --tags epgstation --ask-vault-pass
```

チャンネルスキャン（初回とチャンネルが変わったときだけ。地上波で数分〜十数分かかる）:

```sh
# Mirakurun が channels.yml を書き換え、そのまま使われる
curl -X PUT "http://192.168.10.55:40772/api/config/channels/scan?type=GR&setDisabledOnAdd=false&refresh=true"
```

スキャンの結果を固定する場合は、`/opt/epgstation/mirakurun/channels.yml` の内容を `host_vars` の `epgstation_channels` に書く（以降は Ansible が channels.yml を書き、スキャンで書き換えても次の実行で元に戻る）。

- ブラウザ: `http://192.168.10.55:8888/`（EPGStation）
- Mirakurun: `http://192.168.10.55:40772/`

運用規約:

- **EPGStation の「クリーンアップ」（`POST /api/recorded/cleanup`）は、録画ディレクトリにある DB に登録されていないファイルをすべて削除する。** `epgstation_recorded_dir` に EPGStation の外で作ったファイル（導入前からある録画など）がある場合は実行しない。`epgstation_encoded_dir` は専用のディレクトリにし、他の用途のファイルがある場所（SFTPGo で公開しているライブラリなど）は指定しない（role でも `sftpgo_share_dir` は指定できないようにしている）
- EPGStation には認証がないので、LAN の外に公開しない
- チューナーは 1 つなので、同時に録画・視聴できるのは 1 番組だけ。予約が重なった場合は EPGStation の競合表示で確認する。BS/CS を録画する場合は、対応するチューナーを追加して `epgstation_tuners` に書く
- 録画データの容量を監視する（`/mnt/data` の空き容量）
- チューナーやカードリーダーの消費電力が大きい場合は、セルフパワーの USB ハブを使う
- DB のパスワードは、DB の初期化時（volume が空のとき）にだけ使われる。後から変える場合は、MariaDB のユーザーのパスワードも手作業で変える

## メディアサーバー（roles/plex）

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

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags plex
```

初回だけ、サーバーを Plex のアカウントに登録する（未登録のサーバーは LAN の他の PC からは設定できないことがあるので、Pi 自身（127.0.0.1）として接続する）:

```sh
# Mac から SSH のポートフォワードで接続したまま、ブラウザで http://127.0.0.1:32400/web を開く
ssh -o HostKeyAlias=rpi-01 -i ~/.ssh/id_ed25519_rp4 -L 32400:127.0.0.1:32400 genius@192.168.10.55
```

1. Plex のアカウントでサインインし、サーバーに名前を付ける
2. ライブラリを追加する（種類は「その他のビデオ」か「テレビ番組」、フォルダはコンテナ内のパス `/data/encoded`）
3. 登録したら、もう一度 Ansible を実行する（`[要確認]` が出ないこと、設定が戻っていないことを確認する）

以降は LAN 内のクライアント（Plex のアプリ、ブラウザの `http://192.168.10.55:32400/web`）から、同じアカウントでサインインして使う。

#### 視聴済みのファイルを自動で削除する（plex-cleanup）

エンコード済みのライブラリ（Pi）を増やし続けないため、Plex で視聴済みのファイルを一定期間後に削除する。PC にマスターが残る（`Upload-Encoded.ps1` の台帳があるので、消したファイルを PC が上げ直すこともない）。Plex のライブラリは読み取り専用でマウントし、Plex の「メディアの削除を許可」は使わないので、削除は Plex の外の `plex-cleanup`（`roles/plex/files/plex-cleanup`、systemd の `plex-cleanup.timer`）が行う。

| 構成 | 内容 |
|---|---|
| `/usr/local/libexec/plex-cleanup` | Plex の API でライブラリの項目を読み、視聴済みのファイルをホスト側で削除する（Python 標準ライブラリのみ） |
| `/etc/systemd/system/plex-cleanup.{service,timer}` | 毎日（`plex_cleanup_schedule`）実行する。root で動くが、書き込めるのはライブラリ（`ReadWritePaths`）とメトリクスだけ。CPU・I/O は低い優先度 |
| `/run/compose-metrics/plex_cleanup.prom` | 実行結果のメトリクス（Alloy の textfile コレクタが読む。tmpfs） |

- 対象は、`viewCount` が 1 以上で、最後に見た時刻（`lastViewedAt`）から `plex_cleanup_grace_days` 日経った項目のファイル。**未視聴のファイルは消さない**（溜まったときは `/mnt/share` の空き容量のアラートで気づく）。アカウントは 1 つの前提で、Plex のオーナーの視聴で判定する（別のアカウントで見た分は反映されない）
- 安全装置: ファイルのパスをライブラリのディレクトリ（`plex_media_dirs` の `source`）に直し、その中の通常のファイルだけを消す（`realpath` で確かめる。シンボリックリンクと `..` を含むパスは拒否）。1 回の上限 `plex_cleanup_max_deletes`。Plex の API を読めない・エラーのときは何も消さずに失敗する。消したファイルの名前・サイズ・視聴日はログに残る。消した後、空になったディレクトリも消す（ライブラリのディレクトリは残す）。消したあと Plex にライブラリのスキャンを依頼する
- Ansible は、反映のたびに `--dry-run` で実行し（何も消さない）、Plex の API を読めること・消す予定のものを表示する。API の応答が正しくなければ失敗する
- **導入の手順**（`plex_cleanup_dry_run` は `true` が既定）
  1. `ansible-playbook playbooks/site.yml --limit rpi-01 --tags plex`（Plex の登録・ライブラリの作成が済んでいること）
  2. `sudo systemctl start plex-cleanup` → `journalctl -u plex-cleanup -n 50` で、`[dry-run] 削除する:` に出ているファイルが想定どおり（視聴済みで、猶予期間を過ぎたもの）かを確かめる
  3. `host_vars` に `plex_cleanup_dry_run: false` を書いて、もう一度 `--tags plex` を実行する
- 最初の実行で消す件数が `plex_cleanup_max_deletes` を超えるときは、数日に分けて消える。急ぐなら、一時的に上限を上げて `sudo systemctl start plex-cleanup` を実行する
- 一時的に止めるときは `sudo systemctl stop plex-cleanup.timer`（Ansible を実行すると有効に戻る）。やめるときは `plex_cleanup_enabled: false`。見返したいファイルは、Plex で「未視聴にする」か、PC から上げ直す（台帳の行を消す）
- メトリクス（`plex_cleanup_*`）は Terraform のアラート「Plex の視聴済み削除が実行されていない」「Plex の視聴済み削除の失敗」が使う（下記）。名前を変えるときは Terraform と同じ PR で直す

運用規約:

- **リモートアクセス・Relay を有効にしない**（LAN の外に公開しない）。画面で有効にしても、次の Ansible の実行で無効に戻る
- ライブラリは読み取り専用でマウントする。Plex から動画を削除・変更しない（「メディアの削除を許可」は使えない）。最適化（Optimize）・同期も Pi の CPU では使わない
- ライブラリにするディレクトリは USB の ext4 配下の必要なものに限定する
- Plex のデータ（`/mnt/data/plex`）の容量を監視する（ライブラリが大きくなると数 GB になる）

## RSS リーダー（roles/freshrss）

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

```sh
ansible-vault edit inventories/home/vault.yml      # vault_freshrss_password / vault_freshrss_api_password を追加
ansible-playbook playbooks/site.yml --limit rpi-01 --tags freshrss,alloy --ask-vault-pass
```

`http://192.168.10.55:8081/` を PC・スマホのブラウザで開き、`freshrss_user` でログインする。最初の記事は、次の定期取得（最大 30 分後）で入る。すぐに取得するには次を実行する。

```sh
docker exec --user www-data freshrss cli/actualize-user.php --user genius
```

#### 仕分け

2 段階で仕分ける。

1. **1 周目**: タイトルだけを見て、👍（読みたい）・👎（興味がない）・🤔（内容を見ないと判断できない）のどれかを付ける。記事は開かない
2. **2 周目**: 翌朝、サイドバーのラベル 🤔 を開き、要約（「記事の要約」を参照）を読んで 👍 か 👎 を付ける。🤔 は外さない（「タイトルでは判断できない記事」の教師データになる）

「設定 → 表示」の記事のアイコンの表で、「上段」の「要約」とラベルのアイコンの列を有効にすると、記事を開かずに、一覧で要約を読んでラベルを付けられる。

ラベルは、記事のラベルのメニューから選ぶ。PC では、記事を開いて `L` キーでラベルのメニューを開き、続けて数字キーで選べる（キーの割り当ては「設定 → ショートカット」）。

#### フィードを追加・削除する

- 画面から追加・削除してよい。Ansible は、`feeds.opml` の内容が変わったときにだけインポートする
- インポートは追加だけで、`feeds.opml` から消したフィードは解除されない。解除は画面で行い、`feeds.opml` からも消す（残っていると、次に `feeds.opml` を変えたときに戻る）。フィードを解除すると、その記事はラベル付きのものも消える
- 画面での変更を反映するには、次の出力を見て `feeds.opml` を直す。**公開リポジトリなので、トークン入りの URL など非公開のフィードは書かない**

```sh
docker exec --user www-data freshrss cli/export-opml-for-user.php --user genius
```

#### ラベル付きの記事を API で取り出す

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

#### バックアップと復元

毎日、DB（`cli/db-backup.php` で書き出したもの）と設定を `freshrss-<日時>.tar.gz` に固める。書き出した DB を検査してから保存し、古い世代を消す。すぐに実行するには `sudo systemctl start freshrss-backup`、結果は `journalctl -u freshrss-backup`。失敗しても Slack には通知されないので、ときどき `sudo ls -l /mnt/data/freshrss-backup` で日付を確かめる。

復元（今のデータは、バックアップの時点の内容に置き換わる）:

```sh
# SD カードを作り直した場合は、先に Ansible（--tags freshrss）でコンテナを作る
sudo sh -c 'docker exec -i freshrss tar -xzf - -C /var/www/FreshRSS/data < /mnt/data/freshrss-backup/freshrss-<日時>.tar.gz'
docker exec --user www-data freshrss cli/db-restore.php --delete-backup --force-overwrite
sudo systemctl restart freshrss
```

パスワードもバックアップの時点に戻る。API 用は、もう一度 Ansible を実行すると vault の値になる。

#### イメージを更新する

`sudo systemctl start freshrss-backup` でバックアップを取ってから、`freshrss_image` を変えて `--tags freshrss` を実行する（データは volume に残る）。

運用規約:

- LAN の外に公開しない（ルーターのポートを開けない）。HTTP なので、ほかで使っているパスワードを使わない
- `docker volume rm freshrss_data` や `docker compose down -v` を実行しない（記事とラベルが消える）
- バックアップを SFTPGo で公開する場所（`/mnt/share` など）に置かない（パスワードのハッシュを含む）

## 記事の埋め込み（roles/rss_embedding）

FreshRSS の記事とラベルを毎日取り出し、タイトルと本文の埋め込み（文の意味を表すベクトル）を計算して、FreshRSS とは別の DB に貯める。👍 / 👎 から個人用フィルタを作るための土台で、学習やスコアの計算はまだしない。`freshrss` グループのホストに適用する。

| 構成 | 内容 |
|---|---|
| `/opt/rss-embedding/build/` | イメージのビルドに使うファイル。モデルもイメージに入れる |
| `/etc/rss-embedding/api-password` | FreshRSS の API のパスワード（`root` の `0600`）。標準入力でコンテナに渡す |
| `/etc/systemd/system/rss-embedding.{service,timer}` | 記事とラベルの取り込みと、埋め込みの計算（毎日） |
| `/etc/systemd/system/rss-embedding-backup.service` | DB のバックアップ。`rss-embedding.service` が成功すると続けて動く。`RequiresMountsFor` で USB のマウントを待つ |
| Docker の volume `rss_embedding_data` | DB（`rss.sqlite`）。SD カードの p3 |
| `rss_embedding_backup_dir`（既定 `/mnt/data/rss-embedding-backup`） | バックアップ（`root` の `0700`） |

| 変数 | 既定 | 内容 |
|---|---|---|
| `rss_embedding_model` / `rss_embedding_model_revision` / `rss_embedding_model_files` | [`intfloat/multilingual-e5-small`](https://huggingface.co/intfloat/multilingual-e5-small) の 8 bit 量子化版 | モデル（384 次元、日本語・英語に対応）。リビジョンとチェックサムで固定する |
| `rss_embedding_base_image` | `python:3.13-slim-trixie@sha256:…` | ベースのイメージ |
| `rss_embedding_schedule` | `*-*-* 05:20:00` | 実行する時刻（systemd の `OnCalendar`。5 分以内のランダムな遅れがある） |
| `rss_embedding_threads` / `rss_embedding_cpu_shares` | `2` / `128` | 計算に使うスレッドの数と、CPU の配分の重み（録画・エンコードに譲る） |
| `rss_embedding_memory_limit_mb` | `1024` | メモリの上限（MiB）。超えるとこの処理だけが失敗する |
| `rss_embedding_backup_keep` | `14` | 残すバックアップの世代の数 |

- FreshRSS からは API で読むだけで、何も書き込まない。毎回すべての記事を読み、新しいものと内容の変わったものだけを保存・計算する。途中で止まっても、次の実行で続きから計算する
- ラベルは名前のまま保存するので、増やしても設定は要らない。付け替えと取り消しは次の実行で反映される。ただし、カテゴリと同じ名前のラベルは API で区別できないため失敗する
- **FreshRSS から消えた記事は、ラベルごと DB に残る**（保持期間を過ぎたもの、フィードを解除したもの）
- 本文がリンクだけの記事（Hacker News など）は「本文なし」（`body` が `NULL`）として、タイトルの埋め込みだけを計算する。モデルの上限（512 トークン）を超える本文は先頭だけを使い、`truncated` を `1` にする
- モデルを変えると、すべての記事を計算し直す。前のモデルの埋め込みも `model` 列で区別して残る
- メモリの上限は、プロセスの側（`RLIMIT_DATA`）でかける。Raspberry Pi OS は既定でメモリの cgroup が無効で、`docker run --memory` が効かないため
- ONNX Runtime は既定で利用状況を Microsoft に送るので、止めている（`ORT_DISABLE_TELEMETRY`）
- 単独で実行する場合は `--tags rss_embedding`。FreshRSS の API のパスワードを変えたときは、`freshrss` と一緒に実行する

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags rss_embedding --ask-vault-pass

# rpi-01 で実行。すぐに取り込む（初回はすべての記事を計算する）
sudo systemctl start --no-block rss-embedding
journalctl -fu rss-embedding
```

失敗しても Slack には通知されない。ときどき `systemctl status rss-embedding rss-embedding-backup` で結果を確かめる。

#### DB の中身を見る

```sh
DB=/var/lib/docker/volumes/rss_embedding_data/_data/rss.sqlite
sudo python3 -m sqlite3 $DB "SELECT label, COUNT(*) FROM labels GROUP BY label"
sudo python3 -m sqlite3 $DB "SELECT feed_title, COUNT(*), SUM(body IS NULL) FROM articles GROUP BY feed_title"
sudo python3 -m sqlite3 $DB "SELECT model, kind, COUNT(*), SUM(truncated) FROM embeddings GROUP BY model, kind"
```

`embeddings.vector` は float32（リトルエンディアン）× 384 で、長さは 1 に正規化してある（内積がコサイン類似度になる）。表の定義は `roles/rss_embedding/files/rss-embedding` を見る。

#### 復元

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

運用規約:

- `docker volume rm rss_embedding_data` を実行しない（FreshRSS から消えた記事とラベルは、作り直せない）
- 設定やスクリプトを変えるとイメージのタグが変わる。古いイメージは `docker image ls local/rss-embedding` で確かめ、`docker image rm` で消す

## 記事の要約（roles/article_summary）

🤔 を付けた記事の全文を取得し、LLM（Claude の API）で日本語の短い要約（内容・要点・読者）を作る。要約は FreshRSS の拡張が記事の先頭に表示する。`freshrss` グループのホストに適用する。**記事の本文を外部の API に送る。**

| 構成 | 内容 |
|---|---|
| `/opt/article-summary/build/` | イメージのビルドに使うファイル |
| `/etc/article-summary/api-key` | Claude の API キー（`root` の `0600`）。標準入力でコンテナに渡す |
| `/etc/systemd/system/article-summary.{service,timer}` | 毎日の実行 |
| `/usr/local/libexec/article-summary-metrics` | 実行の結果とキーの期限を、下のメトリクスに書く（`ExecStopPost`。失敗・タイムアウトでも動く） |
| `/run/compose-metrics/article_summary.prom` | メトリクス（Alloy の textfile コレクタが読む。tmpfs） |
| `rss-embedding` の DB（`rss.sqlite`）の `summaries`・`api_usage` | 要約（作れなかった理由を含む）と、API の利用額 |
| `/var/lib/article-summaries/<記事の ID>.json` | 拡張が読むファイル。DB から作り直せる |

| 変数 | 既定 | 内容 |
|---|---|---|
| `article_summary_api_key_expires_on` | `""` | API キーの期限（`"2027-01-26"` の形。`host_vars` に書く）。7 日前から Slack に通知する。期限のないキーなら空にする |
| `article_summary_model` | `claude-haiku-5-5` | モデル |
| `article_summary_input_price` / `article_summary_output_price` | `0.10` / `0.50` | 100 万トークンあたりの[料金](https://platform.claude.com/docs/en/about-claude/pricing)（USD）。**モデルを変えたら必ず一緒に直す** |
| `article_summary_monthly_budget_usd` | `2.5` | 月（UTC）の利用額の上限（USD、税抜き） |
| `article_summary_max_articles` | `30` | 1 回に処理する記事の数の上限 |
| `article_summary_feed_min_chars` | `1000` | フィードの本文がこれ以上長ければ、全文を取得せずに使う |
| `article_summary_max_chars` | `30000` | LLM に渡す本文の長さの上限。超えた分は切り、要約に「途中まで」と表示する |
| `article_summary_schedule` | `*-*-* 05:50:00` | 実行する時刻。ラベルを取り込む `rss-embedding`（05:20）の後にする |

- 対象は、🤔 が付いていて、👍 / 👎 がまだなく、要約もない記事だけ。一度作った要約は作り直さない
- 費用は、リクエストの前に「今月の利用額 + 今回の最大の額」が上限を超えないことを確かめ、超えるなら止める。応答を受け取れなかったリクエストは、最大の額で数える。料金の設定に基づく計算なので、**Claude Console でもクレジットの自動追加を無効にしておく**
- 取得は robots.txt に従い、同じサイトには 5 秒以上空ける。LAN 内などの公開でないアドレスには接続しない（リダイレクト先も確かめる）。取得した全文は保存しない
- 本文を取れなかった記事（有料、取得の拒否、PDF など）は、タイトルから推測せず「要約なし」と理由を表示する。一時的な失敗は 3 回まで試す
- 記事の本文は信頼できない入力として扱う。LLM にはツールを持たせず、出力の形式を固定し、表示するときにエスケープする
- 実行のたびに、最初に API キーが使えるかをモデルの情報の API（課金されない）で確かめる。対象の記事が 0 件の日も、期限切れに気づける
- 要約は画面でだけ差し込み、API では返さない（`rss-embedding` が取り込む本文に混ざらないようにするため）

#### 導入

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

#### API キーの更新

期限が切れると API が 401 を返し、新しい要約が増えなくなる。🤔 の記事はあきらめた扱いにならず、キーを更新した後の実行で処理される。

1. Claude Console で新しいキーを作る（古いキーはまだ消さない）
2. vault の `vault_anthropic_api_key` と、`inventories/home/host_vars/rpi-01.yml` の `article_summary_api_key_expires_on` を**両方**変える（期限のないキーなら `""`）
3. `ansible-playbook playbooks/site.yml --limit rpi-01 --tags article_summary --ask-vault-pass`
4. rpi-01 で `sudo systemctl start article-summary` を実行し、成功することを確かめる（期限の日付もこの実行でメトリクスに反映され、通知が解消する）
5. Claude Console で古いキーを消す

#### 確認する

失敗・未実行・キーの期限は Slack に通知される（「ダッシュボード・アラート（terraform/grafana-cloud）」を参照）。「要約なし」の記事や、月の利用額の上限に達したときは通知されないので、次の結果で確かめる。

```sh
DB=/var/lib/docker/volumes/rss_embedding_data/_data/rss.sqlite
# 今月の利用額（USD）
sudo python3 -m sqlite3 $DB "SELECT COUNT(*), ROUND(SUM(cost_usd), 4) FROM api_usage WHERE requested_at >= unixepoch('now', 'start of month')"
# 要約の取得率と、作れなかった理由
sudo python3 -m sqlite3 $DB "SELECT status, source, reason, COUNT(*) FROM summaries GROUP BY 1, 2, 3 ORDER BY 4 DESC"
# あきらめた記事を、次の実行でもう一度試す
sudo python3 -m sqlite3 $DB "DELETE FROM summaries WHERE status = 'failed'"
```

## 監視（roles/alloy）

[Grafana Alloy](https://grafana.com/docs/alloy/latest/) をホストに apt で導入し、ストレージの容量・CPU の温度・CPU・メモリの使用率と、docker compose のサービス・コンテナの状態を Grafana Cloud（無料枠）の Prometheus に送る。`monitoring` グループのホスト（`hosts.yml`）だけに適用する。ダッシュボード・アラート（Slack への通知）は Terraform で管理する（「ダッシュボード・アラート（terraform/grafana-cloud）」を参照）。

| 構成 | 内容 |
|---|---|
| `/etc/apt/sources.list.d/grafana.sources` | Grafana の apt リポジトリ（`apt.grafana.com`） |
| `/etc/alloy/config.alloy` | Alloy の設定（収集 → ラベル付け → filesystem の絞り込み → 送信） |
| `/etc/alloy/grafana-cloud-token` | Grafana Cloud のトークン（`root:alloy` の `0640`。`config.alloy` の `local.file` で読み込む） |
| `/etc/systemd/system/alloy.service.d/10-raspberry-pi.conf` | ExecStart を置き換え、WAL を `/run/alloy/data`（tmpfs）に置き、UI を `127.0.0.1:12345` だけで待ち受ける |
| `/usr/local/libexec/compose-metrics` | compose ファイルにあるコンテナの状態を `/run/compose-metrics/compose.prom`（tmpfs）に書き出す（`alloy_compose_units` があるときだけ） |
| `/etc/systemd/system/compose-metrics.{service,timer}` | `compose-metrics` を 1 分ごとに root で実行する（`alloy_compose_units` があるときだけ） |

| 変数 | 既定 | 内容 |
|---|---|---|
| `alloy_version` | `1.20.1` | Alloy のバージョン（パッケージは hold する） |
| `alloy_remote_write_url` / `_username` / `_token` | （`group_vars/monitoring` から vault を参照） | Grafana Cloud の Prometheus の送信先・インスタンス ID・トークン |
| `alloy_instance` | `inventory_hostname` | `instance` ラベル（`rpi-01` など） |
| `alloy_job` | `integrations/node_exporter` | `job` ラベル（Grafana Cloud の Linux Server インテグレーションと同じ） |
| `alloy_scrape_interval` | `60s` | 収集の間隔（Grafana Cloud の 1 DPM に合わせる。短くしない） |
| `alloy_collectors` | `cpu`, `meminfo`, `loadavg`, `filesystem`, `thermal_zone`, `hwmon`, `uname` | 有効にするコレクタ（ほかは無効） |
| `alloy_filesystem_mount_points` | `/`, `/var/lib/docker`, `/mnt/data`, `/mnt/share` | 容量を送るマウント先（SD カードの p2・p3 と USB） |
| `alloy_compose_units` | `[]`（`group_vars/monitoring` で、ホストが所属する sftpgo / epgstation / plex / freshrss グループから決める） | docker compose を起動する unit。空でなければ `systemd`・`textfile` コレクタを加える |

| 見たいもの | メトリクス |
|---|---|
| ストレージの容量 | `node_filesystem_avail_bytes` / `node_filesystem_size_bytes`（`mountpoint` ラベル） |
| CPU の温度 | `node_thermal_zone_temp{type="cpu-thermal"}`（`node_hwmon_temp_celsius` も同じ値） |
| 低電圧の警告 | `node_hwmon_in_lcrit_alarm_volts{chip="soc:firmware_raspberrypi_hwmon"}`（1 で低電圧） |
| CPU 使用率 | `node_cpu_seconds_total` |
| メモリ使用率 | `node_memory_MemAvailable_bytes` / `node_memory_MemTotal_bytes` |
| マウントの状態 | `node_filesystem_readonly`（1 で読み取り専用。マウントされていなければ系列がない） |
| サービスの状態 | `node_systemd_unit_state{name="sftpgo.service",state="active"}` など（`alloy_compose_units` の unit だけ） |
| コンテナの状態 | `compose_container_up`（1 で running）・`compose_container_unhealthy`（1 で unhealthy）・`compose_container_restart_count`（`unit`・`project`・`service`・`container` ラベル） |
| コンテナの状態の更新 | `node_textfile_mtime_seconds`・`node_textfile_scrape_error` |

- **WAL を SD カードに書かない**: パッケージの ExecStart（`/usr/lib/alloy/alloy-wrapper`）は `--storage.path=/var/lib/alloy/data` を固定で付けるため、drop-in で `alloy run` を直接起動し、`/run/alloy/data`（tmpfs）に置く。サービスの再起動では消えないが（`RuntimeDirectoryPreserve`）、OS の再起動で未送信のデータとともに消える。rpi-01 では 1 分に約 130 系列で、WAL は数十 KB
- USB のマウントは待たない（USB が外れても、SD カードの容量・温度などは送り続ける）
- サービス（unit）の状態は `systemd` コレクタで送る。`unit_include` で `alloy_compose_units` だけに絞る（全 unit を送ると系列が増えるため、`alloy_collectors` には `systemd`・`textfile` を入れない）
- unit は `Type=oneshot` + `RemainAfterExit=yes` なので、起動後にコンテナが落ちても active のまま。そのため、コンテナの状態は `compose-metrics` で別に送る。各 unit の `WorkingDirectory` で `docker compose config` を実行して動いているべきコンテナを決め、`docker container inspect` の状態と合わせて書き出す。compose down で削除されたコンテナや、Docker が止まっているときも 0（動いていない）になる。失敗したときはファイルを更新しない（Grafana の「コンテナの状態を取得できない」で通知される）
- textfile コレクタは `/run/compose-metrics`（`alloy_compose_metrics_dir`）の `*.prom` を全部読む。`roles/plex` の `plex-cleanup` と `roles/article_summary` もここに `plex_cleanup.prom`・`article_summary.prom` を書く（1 日 1 回）。「コンテナの状態を取得できない」は `node_textfile_mtime_seconds` の最新を見るので、これらの更新の直後（数分）は、`compose.prom` が止まっていても検知が遅れる
- `compose-metrics` は 1 回あたり CPU を約 1 秒使う（大半は `docker compose config`）。rpi-01 では送る系列が約 40 増えた（unit 15・コンテナ 15・ほか）
- exporter はマウント先を除外の正規表現でしか絞れないため、`prometheus.relabel` で `alloy_filesystem_mount_points` 以外の `node_filesystem_*` を捨てる（`/run`・`/tmp`・`/boot/firmware` などは送らない）
- 匿名の利用統計の送信（`--disable-reporting`）は無効にしている
- `config.alloy` は `alloy validate` で検証してから置く。drop-in・`config.alloy`・トークンを変更すると Alloy を再起動する
- パッケージは hold し、`apt upgrade`（unattended-upgrades を含む）でバージョンが変わらないようにする。上げるときは `alloy_version` を変える
- `alloy_compose_units` の unit がなければ失敗させる（sftpgo などの role を先に実行する）。`alloy_compose_units` が空なら、`compose-metrics` の timer とファイルを削除する
- 最後に、Alloy の全コンポーネントが正常であること、`127.0.0.1:12345` 以外で待ち受けていないこと、WAL が tmpfs 上にあること、`alloy_compose_units` のすべての unit とコンテナの状態が収集されていること、Grafana Cloud への送信に成功していること（`prometheus_remote_storage_samples_total` − `prometheus_remote_storage_samples_failed_total` が 0 より大きい）を確認する。トークンの誤り（401）などで送信できなければ失敗させる
- `--check` では、Alloy が未インストールの場合はインストールの予定を表示してそこで止まる
- 単独で実行する場合は `--tags alloy`（または `--tags monitoring`）

事前準備（初回だけ）:

1. [Grafana Cloud](https://grafana.com/) のアカウントとスタックを作る（無料枠ではスタックは 1 つ）
2. grafana.com の My Account → スタック → Prometheus の「Details」で、Remote Write Endpoint（`https://.../api/prom/push`）と Username / Instance ID（数字）を確認する
3. Grafana Cloud の Administration → Users and access → Cloud access policies で、Realm をスタック、スコープを **metrics:write だけ**にしたアクセスポリシーを作り、「Add token」でトークンを発行する
4. vault に追加する（項目は `vault.yml.example` を参照）
   ```sh
   ansible-vault edit inventories/home/vault.yml
   # vault_grafana_cloud_prometheus_url / vault_grafana_cloud_prometheus_username / vault_grafana_cloud_metrics_token
   ```

```sh
ansible-playbook playbooks/site.yml --limit rpi-01 --tags alloy --ask-vault-pass
```

送られているメトリクスは、Grafana Cloud の Explore で `{instance="rpi-01"}` などを指定して確認する。使用量（アクティブ系列）は Administration → Cost management（Usage）で確認する。

運用規約:

- Grafana Cloud のトークンは `metrics:write` だけにする（読み取りや管理の権限を付けない）。Terraform（terraform/grafana-cloud）のトークンとは分ける
- 容量を送るマウント先を増やすときは `alloy_filesystem_mount_points` に追加する（絞り込みを外して全部送らない）。terraform/grafana-cloud の `mount_points` にも追加する
- docker compose で動かす role を増やすときは、`group_vars/monitoring` の `alloy_compose_units` にグループを追加する
- アプリのログの収集はこの role の対象外（別 Issue で扱う）

## ダッシュボード・アラート（terraform/grafana-cloud）

roles/alloy が送るメトリクスのダッシュボードとアラートを、Grafana Cloud に [Terraform の Grafana プロバイダ](https://registry.terraform.io/providers/grafana/grafana/latest/docs)で作る。容量不足・高温・メモリ不足・低電圧・Pi の停止・USB ストレージの未マウント・サービスとコンテナの停止、Plex の視聴済み削除の未実行・失敗、Windows の Copy-Recordings の未実行・失敗を Slack に通知する。Ansible の `grafana.grafana` コレクションにはアラートルールのモジュールがないため、Terraform を使う（`terraform plan` で差分を確認でき、コードから消したリソースは Grafana Cloud からも消える）。

| リソース | 内容 |
|---|---|
| `grafana_folder.raspberry_pi` | フォルダ「Raspberry Pi」（ダッシュボードとアラートルールを置く） |
| `grafana_dashboard.raspberry_pi` | ダッシュボード「Raspberry Pi」（`dashboards/raspberry-pi.json.tftpl`） |
| `grafana_contact_point.slack` | Slack の通知先（Incoming Webhook） |
| `grafana_notification_policy.root` | 通知ポリシー（すべてのアラートを Slack に送る。スタックに 1 つだけ） |
| `grafana_rule_group.raspberry_pi` | アラートルール（1 分ごとに評価する） |
| `data.grafana_data_source.prometheus` | Grafana Cloud の Prometheus（スタックに最初からある。名前で参照し、UID は直書きしない） |

ダッシュボード（`instance` を変数にしていて、ホストを切り替えられる）:

- CPU 使用率・メモリ使用率・CPU の温度（現在の値のゲージと推移）
- 低電圧（表示している期間に `rpi_volt` の警告があったか）
- ストレージ（`/`・`/var/lib/docker`・`/mnt/data`・`/mnt/share`）の使用率・空き容量・空き容量の推移
- マウント・サービス・コンテナの状態の推移（state timeline。マウントの空白はマウントされていない期間）
- Copy-Recordings（Windows。`instance` の変数とは関係なく、届いているものすべて）: 最終実行・最終成功からの経過、終わり方（`reason`）の推移、コピー件数
- ゲージの赤はアラートのしきい値（変数）に合わせる

アラートルール（しきい値・継続時間は変数。Slack の通知文には summary のホスト名・マウント先・現在の値が入る）:

| ルール | 条件（既定） | 変数 |
|---|---|---|
| 空き容量の不足 | 空き容量（`avail / size`）が 10% 未満の状態が 5 分続く（マウント先ごと） | `disk_free_percent` / `disk_free_for` |
| 空き容量の不足（マウント先、GiB） | `disk_free_gib_overrides` のマウント先（既定 `/mnt/data`）の空きが 30 GiB 未満の状態が 5 分続く。録画は約 20GB/日で、PC が回収しないと約 1.5 日で埋まるので、割合（10%）より早く通知する。割合のルールも残る | `disk_free_gib_overrides` / `disk_free_for` |
| CPU の高温 | CPU の温度が 75℃ を超えた状態が 5 分続く | `cpu_temp_celsius` / `cpu_temp_for` |
| メモリの不足 | 使えるメモリ（`MemAvailable / MemTotal`）が 10% 未満の状態が 5 分続く | `memory_available_percent` / `memory_available_for` |
| メトリクスが届かない | `instances` のホストのメトリクスが 10 分届かない（Pi の停止・ネットワーク断・Alloy の停止） | `instances` / `no_metrics_for` |
| 低電圧 | `rpi_volt` の低電圧の警告（スロットリングの原因）を検知した | `undervoltage_for` |
| マウントされていない | `mount_points` のマウント先のメトリクスが 5 分届かない（ホストのほかのメトリクスは届いている） | `mount_points` / `mount_missing_for` |
| 読み取り専用のマウント | マウント先が読み取り専用になった（ext4 は I/O エラーで切り替わる） | `readonly_for` |
| サービスの停止 | `alloy_compose_units` の unit が inactive / failed の状態が 5 分続く | `service_down_for` |
| コンテナの停止 | unit が active なのに、compose ファイルにあるコンテナが動いていない状態が 5 分続く | `container_down_for` |
| コンテナの異常 | コンテナのヘルスチェックが unhealthy の状態が 5 分続く | `container_unhealthy_for` |
| コンテナの再起動の繰り返し | コンテナが 15 分に 2 回を超えて再起動した | `container_restarts` / `container_restarts_window` |
| コンテナの状態を取得できない | `compose-metrics` のファイルが 5 分更新されない、または読み込めない | `container_metrics_stale_for` |
| Plex の視聴済み削除が実行されていない | 最後の実行（`plex_cleanup_last_run_timestamp_seconds`）から 30 時間経った（timer の停止・Pi の停止。一度も実行されていなければ検知できない） | `plex_cleanup_no_run_for` |
| Plex の視聴済み削除の失敗 | 最後の実行が失敗（`plex_cleanup_last_success` が 0。Plex の API を読めない・削除できない）の状態が 5 分続く。次の実行で成功すると解決する | `plex_cleanup_failed_for` |
| Claude の API キーの期限 | 記事の要約に使うキーの期限（`article_summary_api_key_expires_on`）まで 7 日を切った。期限が空なら通知しない | `article_summary_key_expiry_days` |
| Claude の API キーが無効 | 記事の要約の最後の実行で、API がキーを拒否した（401。`article_summary_last_auth_error` が 1）状態が 5 分続く。次の実行で成功すると解決する | `article_summary_failed_for` |
| 記事の要約の失敗 | 最後の実行が 401 以外で失敗（`article_summary_last_success` が 0。残高の不足・障害など）の状態が 5 分続く。次の実行で成功すると解決する | `article_summary_failed_for` |
| 記事の要約が実行されていない | 最後の実行（`article_summary_last_run_timestamp_seconds`）から 30 時間経った（timer の停止・Pi の停止。一度も実行されていなければ検知できない） | `article_summary_no_run_for` |
| Copy-Recordings が実行されていない | 最後の実行から 26 時間経った（タスクスケジューラ・PC・Alloy の停止） | `copy_recordings_no_run_for` |
| Copy-Recordings の成功が続いていない | 実行はされているが、最後の成功から 48 時間経った（成功したことがない場合を含む） | `copy_recordings_no_success_for` |
| Copy-Recordings の失敗 | `reason` が `config` / `epgstation` / `auth` / `failed` / `delete_stopped` の状態が 30 分続く（`recording` は異常ではない） | `copy_recordings_failed_for` |

| 変数 | 既定 | 内容 |
|---|---|---|
| `grafana_url` | （必須・sensitive） | スタックの URL（`https://<stack>.grafana.net`） |
| `grafana_auth` | （必須・sensitive） | Terraform 用のサービスアカウントのトークン |
| `slack_webhook_url` | （必須・sensitive） | Slack の Incoming Webhook の URL |
| `prometheus_data_source_name` | `grafanacloud-<stack>-prom` | Prometheus のデータソース名（スタックの URL から決める） |
| `job` | `integrations/node_exporter` | `job` ラベル（roles/alloy の `alloy_job`） |
| `instances` | `["rpi-01"]` | 停止を検知するホスト（roles/alloy を適用したホスト） |
| `copy_recordings_job` | `copy-recordings` | Copy-Recordings のメトリクスの `job` ラベル（`windows/alloy/config.alloy.tmpl`） |
| `repeat_interval` | `4h` | 同じアラートを繰り返し通知する間隔 |
| `disk_free_gib_overrides` | `{ "/mnt/data" = 30 }` | 空き容量（GiB）で早めに通知するマウント先とそのしきい値（割合のルールとは別に増える。マウント先ごとに 1 ルール） |
| `mount_points` | `{ "rpi-01" = ["/", "/var/lib/docker", "/mnt/data", "/mnt/share"] }` | マウントされているべきマウント先（ホストごと。roles/alloy の `alloy_filesystem_mount_points` にそろえる） |

- Pi が止まるとほかのルールはデータがなくなるが、通知は「メトリクスが届かない」だけにする（ほかのルールの `no_data_state` は `OK`）。クエリの失敗は `Error`（DatasourceError）として通知する
- 「メトリクスが届かない」は `absent_over_time` で判定するため、ホストを `instances` に並べる（Alloy を適用したホストを増やしたら追加する）。USB が外れてマウント先のメトリクスが届かなくなった場合は「マウントされていない」で通知する
- 「マウントされていない」は、同じ期間にそのホストの `node_uname_info` が届いているときだけ発火する。同じ scrape のサンプルなので、Pi 全体が止まったときは「メトリクスが届かない」だけが通知される。「コンテナの状態を取得できない」も、2 分以内に届いた値だけで判定し、Pi の停止とは重複させない
- USB が外れると、マウント → unit（`RequiresMountsFor`）→ コンテナの順に止まる。「コンテナの停止」は unit が active のときだけ判定し、unit の停止は「サービスの停止」で通知する（起動中の activating はどちらも通知しない）
- Copy-Recordings のルールは `instance`（PC 名）を一覧にせず、届いているものを対象にする。最後の実行・成功の時刻は `max_over_time(...[7d])` で見るため、Alloy が止まって系列が消えても未実行を通知できる（PC を一度も送っていない場合は検知できない）。「成功が続いていない」は、実行されているときだけ判定し、「実行されていない」と重複させない。`recording` の後にタスクスケジューラの再試行で `ok` になれば「失敗」は発火しないか解決する
- 高温によるスロットリング（85℃ から）は、その手前の「CPU の高温」で通知する
- アラートはフォルダと名前でまとめて（`group_by`）、30 秒待ってから送る
- Terraform で作ったアラートルール・通知先・通知ポリシーは画面では編集できない（provisioned）。ダッシュボードは画面で変えられるが、次の `apply` で戻る
- state はローカル（`terraform/grafana-cloud/terraform.tfstate`）に置く。Webhook URL などが含まれるため Git 管理外（`.gitignore`）にし、消さないこと（消すと既存のリソースを管理できなくなる）

事前準備（初回だけ。スタックは roles/alloy の事前準備で作ったものを使う。Terraform では管理しない）:

1. Grafana Cloud のスタック（`https://<stack>.grafana.net`。ブラウザで Grafana を開く URL で、roles/alloy の送信先の `https://prometheus-prod-...grafana.net` ではない）の Administration → Users and access → Service accounts で、Terraform 専用のサービスアカウント（Role は Admin）を作り、「Add service account token」でトークン（`glsa_...`）を発行する
2. Slack で通知を送るチャンネルの Incoming Webhook を作り、URL（`https://hooks.slack.com/services/...`）を控える
3. Terraform（1.14 系）をインストールする（`brew install terraform` など）
4. `terraform.tfvars` を作る（`TF_VAR_grafana_url` などの環境変数で渡してもよい）
   ```sh
   cd terraform/grafana-cloud
   cp terraform.tfvars.example terraform.tfvars
   # grafana_url / grafana_auth / slack_webhook_url を設定する
   ```

```sh
cd terraform/grafana-cloud
terraform init
terraform plan    # 差分を確認する
terraform apply
terraform plan    # 続けて実行すると差分がない（No changes）
```

意図して止めるとき（メンテナンス・USB の交換など）は、先に Grafana の Alerting → Silences でサイレンスを作る（例: `instance=rpi-01` と `alertname=サービスの停止` など。期限付き）。サイレンスは Terraform では管理しない。止めたまま運用を続ける role は、`alloy_compose_units`（グループ）や `mount_points` から外す。

通知を確認するときは、`terraform.tfvars` でしきい値を一時的に変えて（例: `cpu_temp_celsius = 30`、`cpu_temp_for = "0s"`）`apply` すると Slack に通知が届き、戻して `apply` すると解決（Resolved）の通知が届く。`sudo systemctl stop alloy` で Alloy を止めると、10 分後に「メトリクスが届かない」が通知される。`sudo docker stop sftpgo` で（unit は active のまま）コンテナを止めると「コンテナの停止」が、`sudo systemctl stop mnt-data.mount` で USB をアンマウントすると（依存しているサービスも止まる）「マウントされていない」と「サービスの停止」が通知される。

運用規約:

- ダッシュボード・アラート・通知の変更は Terraform で行う（画面で変えても次の `apply` で戻る）。ダッシュボードを画面で作り直した場合は、JSON を書き出して `dashboards/raspberry-pi.json.tftpl` に反映する（`${...}` は Terraform が埋めるため、Grafana の変数は `$instance` の形で書く）
- サービスアカウントのトークンは Terraform 専用にし、Alloy のトークン（`metrics:write` だけ）とは分ける
- Terraform・プロバイダのバージョンを上げるときは `versions.tf` を変え、`terraform init -upgrade` と `terraform providers lock -platform=darwin_arm64 -platform=darwin_amd64 -platform=linux_amd64 -platform=linux_arm64` で `.terraform.lock.hcl` を更新してコミットする
- アプリのログのアラートはここでは扱わない（ログの収集の Issue で扱う）

## Raspberry Pi を追加する

1. `inventories/home/hosts.yml` にホストを追加
2. `inventories/home/host_vars/<hostname>.yml` を作成
3. 上記「SD カードを準備する」の手順で SD カードを作成
4. 用途別の設定が必要なら `roles/<role>/` を作り、グループと playbook に紐づける

## 使い方

```sh
ansible-galaxy collection install -r requirements.yml

# 全台（sftpgo・epgstation・freshrss・monitoring グループのホストがあるため vault のパスワードが必要）
ansible-playbook playbooks/site.yml --ask-vault-pass

# 特定のホストだけ
ansible-playbook playbooks/site.yml --limit rpi-01
```
