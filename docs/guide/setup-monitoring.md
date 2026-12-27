# 監視（Alloy・Grafana Cloud・Slack）の準備

仕様は [spec/alloy.md](../spec/alloy.md)（Pi 側）と [spec/grafana-cloud.md](../spec/grafana-cloud.md)（ダッシュボード・アラート）。Windows PC 側は [setup-windows.md](setup-windows.md)。

## Pi のメトリクスを送る（roles/alloy）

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

## ダッシュボード・アラートを作る（terraform/grafana-cloud）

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

## 意図して止める（サイレンス）

意図して止めるとき（メンテナンス・USB の交換など）は、先に Grafana の Alerting → Silences でサイレンスを作る（例: `instance=rpi-01` と `alertname=サービスの停止` など。期限付き）。サイレンスは Terraform では管理しない。止めたまま運用を続ける role は、`alloy_compose_units`（グループ）や `mount_points` から外す。

## 通知を確認する

通知を確認するときは、`terraform.tfvars` でしきい値を一時的に変えて（例: `cpu_temp_celsius = 30`、`cpu_temp_for = "0s"`）`apply` すると Slack に通知が届き、戻して `apply` すると解決（Resolved）の通知が届く。`sudo systemctl stop alloy` で Alloy を止めると、10 分後に「メトリクスが届かない」が通知される。`sudo docker stop sftpgo` で（unit は active のまま）コンテナを止めると「コンテナの停止」が、`sudo systemctl stop mnt-data.mount` で USB をアンマウントすると（依存しているサービスも止まる）「マウントされていない」と「サービスの停止」が通知される。
