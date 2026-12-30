# Windows PC の準備

仕様（環境変数・ログ・メトリクス・スクリプトの動作）は [spec/windows-scripts.md](../spec/windows-scripts.md)。

## 録画データを PC へコピーする

```powershell
Copy-Item .env.ps1.example .env.ps1     # 値を書く（.env.ps1 は Git 管理外）
.\scripts\Copy-Recordings.ps1

# 録画を PC へ移動する（.env.ps1 で SFTPGO_USER = 'encoder'、SFTPGO_REMOTE_DIR = '/recorded' にする）
.\scripts\Copy-Recordings.ps1 -DeleteAfterCopy -WhatIf   # コピー・削除するファイルを表示するだけ
.\scripts\Copy-Recordings.ps1 -DeleteAfterCopy
```

## 実行結果を Grafana Cloud に送る

Alloy の導入（初回だけ。管理者権限の PowerShell で）:

1. Grafana Cloud の Cloud access policies で、Realm をスタック、スコープを **metrics:write と logs:write だけ**にしたポリシーを作り、トークンを発行する（Pi 用や Terraform 用のトークンとは分ける）
2. grafana.com の My Account → スタック → Prometheus と Loki の「Details」で、URL と Username / Instance ID（数字）を確認する
3. `.env.ps1` に `GRAFANA_CLOUD_*` を書く（`.env.ps1.example` を参照。`.env.ps1` は Git 管理外）
4. 実行する

```powershell
.\scripts\Install-Alloy.ps1
```

- 送信されたか確認するには、Grafana Cloud の Explore で `{job="copy-recordings"}`（Loki・Prometheus）を指定する。`copy_recordings_*` は、`Copy-Recordings.ps1` を 1 回実行してから約 1 分後に見える

## タスクスケジューラに登録する

`\MyTasks\CopyRecordings`（毎日 3:00 に起こしてコピー）と `\MyTasks\SleepAfterCopy`（スリープ専用）を、設定ファイルの内容どおりに登録する。SYSTEM で実行するので、データフォルダの既定は `C:\ProgramData\CopyRecordings`。

1. `windows\tasks\tasks.psd1.example` を `tasks.psd1` にコピーして編集する（Git 管理外。引数・時刻・復帰イベントのトリガー・制限時間などを、コメントを見ながら変える。スクリプトのパスは書かなくてよい）
2. 管理者権限の PowerShell で、まず `.\scripts\Register-Tasks.ps1 -WhatIf`（何も変えず、登録されるタスクと現在との差分だけ表示する）
3. 問題なければ `.\scripts\Register-Tasks.ps1`

- 2 回続けて実行して `[unchanged]` になれば、登録は設定ファイルと一致している。`-TaskPath '\MyTasksTest\'` を付けると、別のフォルダに試しに登録できる
- 運用: スクリプトが `.env.ps1`（リポジトリ直下）を読むので、SYSTEM で実行するならそのファイルを SYSTEM が読めるようにしておく（ユーザーのフォルダ配下に置かない）
- ログとメトリクスの出力先は、スクリプトと Alloy の設定（`DATA_DIR`）で同じにする。`COPY_RECORDINGS_DATA_DIR` を変えたら `Install-Alloy.ps1` も再実行する

## 実行後にスリープへ戻す

設定ファイル（`tasks.psd1`）で、`SleepAfterCopy` を（トリガーなしで）登録し、`CopyRecordings` の `Arguments` に `'-SleepAfter'` を入れる。変えたら `.\scripts\Register-Tasks.ps1` を再実行する。

- 動作確認: `.\scripts\Sleep-Computer.ps1 -WhatIf`（待たず、スリープもしない）

## 復帰イベントでも起動する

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

## 録画をエンコードキューに登録する

1. `windows\amatsukaze\encode-profiles.csv.example` を `encode-profiles.csv` にコピーし、`キー,プロファイル名` を 1 行ずつ書く（UTF-8。Git 管理外）。上の行が優先。`#` で始まる行は無視
2. `.env.ps1` に `ENCODE_OUTPUT_DIR`（エンコード済みの保存先）を書く（`.env.ps1.example` 参照。日本語を含むなら `.env.ps1` を **BOM 付き UTF-8** で保存する）
3. 動作確認: `.\scripts\Add-EncodeTasks.ps1 -WhatIf`（登録せず、どのファイルがどのプロファイルになるかだけ表示。ログも書かない）
4. コピーの直後に自動で登録し、エンコードが終わってからスリープさせる（下記）

設定ファイル（`tasks.psd1`）を次のようにして、`.\scripts\Register-Tasks.ps1` を再実行する（`tasks.psd1.example` はこの形）。

- `CopyRecordings` の `Arguments` に `'-EncodeAfter'`: コピーのあと、スリープ用タスクを起動する前に `Add-EncodeTasks.ps1` を実行する
- `SleepAfterCopy` の `Arguments` に `'-WaitForEncode'`: Amatsukaze のキューが空になるまでスリープしない
- `SleepAfterCopy` の `ExecutionTimeLimitHours` を 14 にする: 1 時間のままだと、エンコード待ちの途中でタスクが止められる（`-MaxEncodeWaitHours` の既定 12 より長くする）

- `SleepAfterCopy` の `Arguments` に `'-UploadAfterEncode'` を足すと、エンコードが終わったあと（スリープの前）に、アーカイブから Pi のライブラリへ補充する（次の節）
- **Amatsukaze 自身の「終了後の動作」（スリープ）は「何もしない」にする。** 有効だと、キューが空になった 45 秒後に Amatsukaze がスリープさせ、待機中の `SleepAfterCopy` が凍る（2026-11-14 に発生）。凍ったタスクは次の復帰（手動でも）で再開する。そのため、スリープの直前にもう一度、直近の復帰が **タイマーによるものか** を確かめ、手で起こした PC（電源ボタンなど）ならスリープしない（`sleep: Not sleeping: the PC was woken by something other than a timer while waiting` がログに出る）。スリープは `Sleep-Computer.ps1` に任せる
- **Amatsukaze のサーバーはログイン中のセッションで動いている**（`AmatsukazeGUI.exe -l server`。サービスではない）。サインアウトや再起動のあとは、起動し直さないと登録に失敗する。スリープからの復帰では、ログイン状態（ロック画面）が残るので問題ない
- 単体で毎日実行したいときは、`Add-EncodeTasks.ps1` を実行するタスクを別に登録する（`-WakeToRun` は、起こしたい場合だけ付ける）
- Amatsukaze のサーバー（既定 `localhost:32768`）が起動していないと登録に失敗する。そのファイルは記録されず、次の実行でやり直す

## アーカイブから Pi のライブラリへ補充する

番組ごとに、Pi の未視聴が 10 件になるまで古い順に送る。仕様は [windows-scripts.md](../spec/windows-scripts.md#アーカイブから-pi-のライブラリへ補充するscriptsupload-encodedps1)。

1. Mac で Pi 側を反映する。`/status` のディレクトリは plex role が作るので、**初回は plex を先に**実行する（どちらもコンテナが再起動することがある。再生・転送していないときに行う）

   ```sh
   ansible-playbook playbooks/site.yml --limit rpi-01 --tags plex
   ansible-playbook playbooks/site.yml --limit rpi-01 --tags sftpgo --ask-vault-pass
   ```

2. `.env.ps1` に `UPLOAD_SOURCE_DIR`（番組ごとのフォルダがあるアーカイブ）を書く（日本語を含むなら UTF-8 BOM 付きで保存する）
   番組フォルダのサブフォルダ（年別など）は送らない。送るなら `UPLOAD_INCLUDE_SUBFOLDERS` を `1` にする
3. 送りたくない番組があれば、`windows\library\exclude.txt.example` を `exclude.txt` にコピーして書く
4. 送る予定を確かめてから実行する。初回は件数が多く時間がかかるので、手で実行しておく

   ```powershell
   .\scripts\Upload-Encoded.ps1 -WhatIf   # 予定を表示するだけ（何も書かない）
   .\scripts\Upload-Encoded.ps1
   ```

- 毎晩自動で送るには、`tasks.psd1` の `SleepAfterCopy` の `Arguments` を `@('-WaitForEncode', '-UploadAfterEncode')` にして `.\scripts\Register-Tasks.ps1` を再実行する。流れは `CopyRecordings` → `Add-EncodeTasks.ps1` → `SleepAfterCopy` → エンコード完了 → 補充 → スリープ。タイマーで起こした PC だけで動く（手で起こした PC では、エンコードの待ちも補充もしない）。結果は `copy-YYYYMMDD.log` の `sleep:` の行（`upload:` 付き）に 1 行出る。スリープの判定には影響しない
- PC で見たなどの理由で送りたくないファイルは、除外リストに `番組フォルダ名/日付` を書く

## テキストを音声にする

仕様と検証の結果は [spec/windows-tts.md](../spec/windows-tts.md)。NVIDIA の GPU が必要（CPU でも動くが、音声の長さの約 3 倍の時間がかかる）。

1. [Irodori-TTS](https://github.com/Aratako/Irodori-TTS) を入れる。最新版ではなく、検証したコミットを使う（モデルの世代が変わると動かなくなるため）。別の場所に置くなら、`.env.ps1` に `IRODORI_TTS_DIR` を書く

   ```powershell
   git clone https://github.com/Aratako/Irodori-TTS.git C:\projects\Irodori-TTS
   cd C:\projects\Irodori-TTS
   git checkout f3c7855
   uv sync --extra cu132
   ```

2. テキストファイルを渡して変換する。渡し方・サンプル・読み違いの直し方は [scripts/README.md](../../scripts/README.md)。初回だけモデル（約 5 GB）をダウンロードする

### Irodori-TTS を更新する

`git pull` で更新されるのはコードだけで、モデルは変わらない。コードが新しい世代の専用になると、`scripts/irodori_tts.py` に書いてあるモデル（v5-Small）を読めなくなる。

1. `C:\projects\Irodori-TTS` で変更を見る。新しい世代の公開（`Release Irodori-TTS v…`）があれば、更新せず、先にスクリプトの対応を決める

   ```powershell
   git fetch
   git log --oneline HEAD..origin/main
   ```

2. 問題がなければ `git checkout origin/main` と `uv sync --extra cu132` を実行し、短いテキストを 1 件変換して確かめる
3. 動いたら、この手順と [spec/windows-tts.md](../spec/windows-tts.md) のコミットを書き換える。動かなければ `git checkout f3c7855` と `uv sync --extra cu132` で戻す
