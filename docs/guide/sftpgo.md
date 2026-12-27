# ファイル共有（SFTPGo）の手順

仕様（構成・変数・権限）は [spec/sftpgo.md](../spec/sftpgo.md)。

## ユーザーを追加する・反映する

```sh
openssl passwd -6                                  # パスワードのハッシュを生成
ansible-vault edit inventories/home/vault.yml      # vault_sftpgo_encoder_password_hash などを追加
ansible-playbook playbooks/site.yml --limit rpi-01 --tags sftpgo --ask-vault-pass
```

## ライブラリを移す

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

## API・ブラウザ・WebDAV で使う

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
