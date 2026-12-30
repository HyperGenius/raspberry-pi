# Raspberry Pi の準備

## vault のパスワードをキーチェーンに登録する

`ansible.cfg` の `vault_password_file` が `bin/vault-pass` を実行し、macOS のログインキーチェーンからパスワードを取り出す。Mac ごとに 1 回登録すれば、`ansible-playbook` と `ansible-vault` にパスワードのオプションは要らない。

```sh
# -w を最後に置き、値は書かない（入力を求められる。引数に書くとシェルの履歴に残る）
security add-generic-password -a "$(id -un)" -s raspberry-pi-ansible-vault -w

bin/vault-pass >/dev/null && echo OK   # 取り出せることを確認
```

- 登録したパスワードを変えるときは `-U` を付ける（`security add-generic-password -U -a ... -s ... -w`）
- vault を使わない role の実行でも `bin/vault-pass` は動く。登録していないと、どの実行も失敗する
- キーチェーンを使えないとき（SSH で入った Mac でロックされているなど）は、`--ask-vault-pass` を付けるとパスワードを手で入力できる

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
   ansible-playbook playbooks/prepare_sd.yml -e target=rpi-01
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

## Raspberry Pi を追加する

1. `inventories/home/hosts.yml` にホストを追加
2. `inventories/home/host_vars/<hostname>.yml` を作成
3. [SD カードを準備する](#sd-カードを準備する初回起動前)の手順で SD カードを作成
4. 用途別の設定が必要なら `roles/<role>/` を作り、グループと playbook に紐づける
