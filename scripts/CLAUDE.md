# scripts/（Windows PC 用 PowerShell）

利用者向けの手順は docs/guide/setup-windows.md、仕様・実装の理由・これまでに分かった実機の挙動は docs/spec/windows-scripts.md。中身を変える前に、対象のスクリプトの節を読む。

## 守ること
- **Windows PowerShell 5.1 と PowerShell 7 の両方で動かす。** 変更後は両方で実行して確かめる（`powershell` と `pwsh`）
- 日本語は書かない（スクリプト内は ASCII。5.1 は BOM なしの UTF-8 を ANSI として読む）。ログ・`.prom` は BOM なし UTF-8 で書く
- 終了は必ず `Complete-Run`（`Copy-Recordings.ps1`）を通す。直接 `exit` するとメトリクスが書かれない
- `-WhatIf` ではファイルを書かない（ログ・メトリクス・コピー・削除のどれも）
- `exit_reason` の値と `copy_recordings_*` の名前は Terraform が使う契約。増減は Mac 側と合わせる（.claude/rules/metrics-contract.md）
- `Copy-Recordings.ps1` の中でスリープしない。`-SleepAfter` は別タスク（`Sleep-Computer.ps1`）を起動するだけ
- SYSTEM のタスクで動くスクリプトは、失敗が画面に出ない。起動直後にログを 1 行書き、`trap` で失敗をログに残す（`Sleep-Computer.ps1` が最初の実機の実行で何も残さず、原因を後から追えなかった）
- ドキュメントに Windows のパス（`C:\projects\MyProducts\raspberry-pi\...`）を書くとき、スクリプトや here-document 経由で書くと `\r` `\t` `\n` などが制御文字になって消える（以前、`SleepAfterCopy` の登録例で `raspberry-pi` の `\r` が欠け、タスクが 2 回続けて起動に失敗した）。書いたあとに `grep` でパスを確認し、Edit ツールで直す
- 「スリープしなかった」と言われたら、まず `copy-YYYYMMDD.log` の有無を見る。ログがない日は、スリープ以前に `CopyRecordings` が起動していない（タスクスケジューラの履歴 ID 129/114 と、System ログの復帰イベントで確かめる）。スリープ自体はイベント（Kernel-Power 187・42）と Power-Troubleshooter ID 1 の `SleepTime` で、実際に入ったか分かる
- 電源・復帰まわりの文言は環境で違う。タイマー復帰は、この PC では `Device -ACPI Wake Alarm`（タスク名は出ない）。推測で書かず、システムログの実物（`Get-WinEvent`、Power-Troubleshooter ID 1）で確かめる
- タスクスケジューラの登録は `Register-Tasks.ps1` と `windows/tasks/tasks.psd1` だけで行う。ドキュメントに `Arguments += ...` や `Triggers + ...` のような「既存のタスクに足す」コマンドを書かない（2 回実行すると重複する）。タスクの項目を増やしたら、`Get-TaskSignature`（比較）にも足す
- `foreach ($x in @($v))` は、`$v` が `$null` のとき 5.1 でも 7 でも要素 1 つ（`$null`）になる。省略できる設定は `foreach ($x in $v)`（0 回）で回す
- 変数名の大文字小文字は区別されない。`param([string]$Config)` のあとに `$config = ...` と書くと、ハッシュテーブルが文字列にされる（テストで踏んだ）

## 検証の落とし穴
- **`.env.ps1` は環境変数を上書きする**（スクリプトが読み込む）。テストで環境変数を渡しても、リポジトリ直下に `.env.ps1` があると本物の SFTPGo・EPGStation に接続する。テストはスクリプトをスクラッチに複製して（`<tmp>/scripts/` に置けば `..\.env.ps1` が見つからない）、モックの HTTP サーバー（SFTPGo の `/api/v2/user/token` `dirs` `files`、EPGStation の `/api/recording`）に向ける。**`-DeleteAfterCopy` を本物に向けて試さない**
- 一時ファイルは Claude のスクラッチ用ディレクトリに置く。`COPY_RECORDINGS_DATA_DIR` をそこに向ければ、本番のログ・メトリクスを汚さない
- 管理者権限・実機のスリープが必要なものは、ここでは実行できない（`Install-Alloy.ps1` の導入、`Sleep-Computer.ps1` の実スリープ）。構文チェック（`[Management.Automation.Language.Parser]::ParseFile`）と `-WhatIf` までにして、実機の結果はユーザーに頼む
- Bash から長い PowerShell／Python を here-document で渡すと、引用符で壊れることがある。長いものはファイルに書いて実行する

## 検証の方法（手元でできること）
- モックサーバー: SFTPGo の `GET /api/v2/user/token`（Basic 認証）、`/api/v2/user/dirs?path=`（`name`・`size`・`mode` の配列。ディレクトリは `mode` に 2147483648 のビット）、`/api/v2/user/files?path=`（本体）、EPGStation の `GET /api/recording`（`total`・`records`）を返す小さな HTTP サーバー。ポートを分けて「録画中」「接続不可」「認証エラー」を作る
- `copy_recordings_exit_reason` の 7 通りを、5.1 と 7 の両方で実行して `.prom` とログを見る
- Alloy: `windows/CLAUDE.md` の検証の手順
- 実機でしか確かめられないもの: Alloy の導入、タイマー復帰後のスリープ、SYSTEM としての `.env.ps1` の読み込み

## Windows PowerShell 5.1 の癖（すでに踏んだもの）
- `Invoke-RestMethod` は charset のない JSON を ISO-8859-1 として読む → `Invoke-WebRequest` + `RawContentStream` を UTF-8 で自分で復号
- `Invoke-WebRequest` の `.Content` は、`application/octet-stream` のとき `byte[]`（`SHA256SUMS` など拡張子のないファイル）
- `-OutFile` などは `[ ]` をワイルドカードとして扱う（録画名に含まれる）→ `-LiteralPath` と .NET の API
- `ConvertFrom-Json` の配列は `@(...)` で包むと入れ子になる
- `Invoke-WebRequest` は進捗表示で極端に遅い → `$ProgressPreference = 'SilentlyContinue'`
