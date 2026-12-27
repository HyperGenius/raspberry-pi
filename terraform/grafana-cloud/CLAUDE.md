# terraform/grafana-cloud/

仕様（アラートルールの一覧・変数・設計の理由）は `docs/spec/grafana-cloud.md`、準備・適用・通知の確認の手順は `docs/guide/setup-monitoring.md`。メトリクスの名前は `.claude/rules/metrics-contract.md`。

- ダッシュボード・アラート・通知は Terraform で変える（画面で変えても次の `apply` で戻る）
- `terraform apply` は本番の Grafana Cloud に反映される。先に `plan` の差分を見せ、ユーザーの確認を取ってから実行する
- state（`terraform.tfstate`）はローカルにしかない。消さない。Webhook URL などを含むので、コミットせず、中身を表示しない。`terraform.tfvars` も同じ
- `dashboards/raspberry-pi.json.tftpl` では、`${...}` は Terraform が埋める。Grafana の変数は `$instance` の形で書く
- アラートのしきい値と継続時間は変数にする（`variables.tf`）。ルールや変数を変えたら `docs/spec/grafana-cloud.md` の表も直す
- Pi が止まったときに通知が重複しないようにする（ほかのルールの `no_data_state` は `OK`。止まったことは「メトリクスが届かない」だけが知らせる）
- バージョンを上げるときは `versions.tf` を変え、`.terraform.lock.hcl` を 4 つのプラットフォーム分で更新してコミットする（コマンドは仕様の「運用規約」）
- 変更したら `terraform fmt -check` と `terraform validate` を通す
