# raspberry-pi

Raspberry Pi の IaC（Ansible: `roles/` `playbooks/` `inventories/`）、監視（`terraform/grafana-cloud`）、Windows PC 側のスクリプト（`scripts/` `windows/`）。

- 仕様は `docs/spec/`、手順は `docs/guide/`。一覧は README.md。**変数・挙動・手順を変えたら、対応するドキュメントを同じ PR で直す**（README には書き足さない）
- ディレクトリごとの注意は各ディレクトリの CLAUDE.md、またがる注意は `.claude/rules/`（対象のファイルを読むと自動で読み込まれる）
- 作業は Windows と Mac に分かれる。Ansible・Terraform は Mac、`scripts/`・`windows/` は Windows で実装・検証してきた。両方にまたがる変更（メトリクス名など）は、片側だけで変えない
- 秘密情報は Git に入れない: `.env.ps1`（Windows）、`vault.yml`（Ansible）、`*.tfvars`（Terraform）。例は `.env.ps1.example` `vault.yml.example` `terraform.tfvars.example`
- 改行は Git が LF に正規化する（`core.autocrlf=true`）。Windows の作業ツリーは CRLF になる。差分が全行に出たら、行末が混ざっている（`git diff --ignore-cr-at-eol` で確認）
- Issue → ブランチ（`feature/<番号>-<内容>`）→ PR の流れ。コミットメッセージは英語（ドキュメント・Issue・PR 本文は日本語）
