# 基盤（全台共通の設定・ストレージ・Docker・時刻）

SD カードの準備と Pi の追加の手順は [guide/setup-pi.md](../guide/setup-pi.md)。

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

### 運用規約（USB ストレージ）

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

### 運用規約（Docker）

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
  - `docker.service` も待たせる。電源が落ちた後は、`compose down` されずに残ったコンテナ（`restart: unless-stopped`）を、dockerd が `epgstation.service` より先に起動するため。そのため sftpgo・plex・freshrss・silverbullet の起動も同期まで待つ（2026-10-11 の起動では、Docker の起動から同期まで約 7 秒）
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
