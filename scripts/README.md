# scripts/ 開発者向けメモ

利用者向けの手順（環境変数、タスクスケジューラの登録、Alloy の導入）は docs/guide/setup-windows.md、仕様は docs/spec/windows-scripts.md にある。ここは中身を変える人向け。

| ファイル | 役割 |
|---|---|
| `Copy-Recordings.ps1` | SFTPGo（REST API）から録画を PC へコピー（`-DeleteAfterCopy` で移動）。ログとメトリクスを書く |
| `Add-EncodeTasks.ps1` | 録画フォルダの `*.m2ts` を、ファイル名のキーで選んだプロファイルで Amatsukaze のキューに登録（対応表は `../windows/amatsukaze/encode-profiles.csv`）。ログは `<データ>\logs\encode-*.log`、登録済みは `submitted.txt` |
| `Upload-Encoded.ps1` | `ENCODE_OUTPUT_DIR` のエンコード済みを SFTPGo の `/encoded` にアップロード（Pi のライブラリ）。アップロード済みの台帳 `<データ>\uploaded.txt` を PC 側に持つ。ログは `<データ>\logs\upload-*.log`（データは `UPLOAD_ENCODED_DATA_DIR`、既定 `%ProgramData%\UploadEncoded`） |
| `Register-Tasks.ps1` | `../windows/tasks/tasks.psd1`（`.example` をコピーして作る。Git 管理外）の定義どおりに `\MyTasks\CopyRecordings` と `\MyTasks\SleepAfterCopy` を登録する（管理者権限）。冪等。`-WhatIf` で差分だけ表示 |
| `Install-Alloy.ps1` | Grafana Alloy の導入と設定の配置（管理者権限） |
| `Sleep-Computer.ps1` | タスクに起こされた PC をスリープに戻す（`\MyTasks\SleepAfterCopy` タスクから起動） |
| `../windows/alloy/config.alloy.tmpl` | Alloy の設定のテンプレート |

## 全体の流れ

```
タスクスケジューラ \MyTasks\CopyRecordings (SYSTEM, 3:00, WakeToRun)
  └─ Copy-Recordings.ps1 -DeleteAfterCopy [-EncodeAfter] [-SleepAfter]
       ├─ <データ>\logs\copy-YYYYMMDD.log        ──┐
       ├─ <データ>\metrics\copy_recordings.prom  ──┼─ Alloy (サービス) ─→ Grafana Cloud (Loki / Prometheus)
       ├─ (-EncodeAfter) 子プロセスで Add-EncodeTasks.ps1 → AmatsukazeAddTask.exe（ログは encode-YYYYMMDD.log）
       └─ (-SleepAfter) Start-ScheduledTask \MyTasks\SleepAfterCopy
              └─ Sleep-Computer.ps1 [-WaitForEncode] [-UploadAfterEncode]: 復帰元の確認 → (Amatsukaze のキューが空になるまで待つ)
                   → (子プロセスで Upload-Encoded.ps1 -MinAgeMinutes 0。ログは upload-YYYYMMDD.log) → 120 秒待つ → スリープ
```

`<データ>` は `COPY_RECORDINGS_DATA_DIR`（既定 `%ProgramData%\CopyRecordings`）。ダッシュボード・アラートは `terraform/grafana-cloud`。

## Copy-Recordings.ps1

処理の順序: `.env.ps1` 読み込み → ログ・メトリクスのフォルダ準備 → 設定の確認 → EPGStation の録画確認 → 再帰コピー（必要なら 1 ファイルずつ削除）→ `Complete-Run`。

- **終了は `Complete-Run <reason> <code>` だけ。** メトリクスを書き、`-SleepAfter` ならスリープ用タスクを起動してから `exit` する。`reason` は `ok` / `recording` / `config` / `epgstation` / `auth` / `failed` / `delete_stopped`（`exit_reason` ラベルにそのまま出る）
- 終了コードは `ok` だけ 0。`recording`（録画中でコピーしなかった）も 1 にしている: タスクの再試行（`-RestartCount 3`、10 分おき）を動かすため
- `copy_recordings_last_success_timestamp_seconds` は、前回の `.prom` から正規表現で引き継ぐ（失敗や `recording` で 0 に戻さない）。「未実行」と「成功が続いていない」を別に判定できる
- `.prom` は一時ファイル（`.tmp`）に書いて `Move-Item -Force`。windows_exporter が書きかけを読まない。`.tmp` は textfile に拾われない
- ログの 1 行は `<ISO 8601 の時刻> <INFO|WARN|ERROR> <メッセージ>`。Alloy の `loki.process` が先頭を正規表現で読んで時刻とレベルを取り出す（形式を変えたら `config.alloy.tmpl` も直す）。改行は ` | ` に置き換えて 1 行にする
- ログが書けない（フォルダを作れない）ときは、コピーは続け、ログとメトリクスだけ諦める（警告を出す）。メトリクスはログが使えるときだけ書く
- `-WhatIf` ではログもメトリクスも書かない。スリープ用タスクも起動しない
- `-DeleteAfterCopy` は削除の直前に毎回 EPGStation を確認する。ここを緩めない（録画中のファイルを消す）

## Install-Alloy.ps1

- 手順: 管理者の確認 → `.env.ps1` → データ・`alloy` フォルダ作成（`icacls` で SYSTEM と Administrators のみ。SID 指定なので表示言語に依存しない）→ トークンと `config.alloy` を書く → 未導入ならダウンロード（`SHA256SUMS` で検証）してサイレントインストール → `alloy validate` → サービス再起動 → `127.0.0.1:12345/metrics` の `prometheus_remote_storage_samples_total` − `..._failed_total` が 0 より大きくなるまで最大 2 分待つ
- 何度実行してもよい。導入済み（サービス `Alloy` がある）なら、インストールは行わず、バージョンも変えない（上げるときは手でアンインストールしてから `-AlloyVersion` を付けて実行する）
- インストーラの引数: `/S` `/CONFIG="<path>"` `/DISABLEREPORTING=yes`。サービス名は `Alloy`、LocalSystem
- 送信確認で見ているのは Alloy 自身のメトリクス。`copy_recordings_*` が届くかは、`Copy-Recordings.ps1` を 1 回実行して約 1 分後に Explore で確かめる

## Sleep-Computer.ps1

- スリープを別タスクにしている理由: スリープすると、そのプロセスは次の復帰まで止まる。`Copy-Recordings.ps1` 自身がスリープすると、翌日 3:00 に前回のタスクが「実行中」のままで、新しい実行が始まらない
- スリープする条件: ①直近の復帰イベント（System ログ、`Microsoft-Windows-Power-Troubleshooter`、ID 1）が `-MaxWakeAgeHours`（8）以内で、メッセージに `NT TASK\MyTasks\CopyRecordings` を含む ②待ったあと、入力が `-MinIdleMinutes`（10）以内のセッションがない
- ①の判定は、復帰元の文言に頼る。この PC のタイマー復帰は `Device -ACPI Wake Alarm`（RTC のアラーム）で、**タスク名は出ない**ので、`-WakeSourcePattern`（既定 `Wake Alarm|Timer`）に合うか、`NT TASK\<タスクパス>` を含むかで判定する。電源ボタンや Wi-Fi（`Device -Intel(R) Wi-Fi ...`）の復帰は「スリープしない」と判定されることまで確認済み。限界: タスク以外のタイマー（別のスケジュールタスクなど）で起きた場合も「タイマー復帰」になる
- 実機で確認済み（2026-11-06 3:00）: タイマー復帰 → コピー → `sleep: Started as SYSTEM` → 120 秒待つ → `Going to sleep` → スリープ。それまでの 2 回（11/03・11/04）スリープしなかった原因は、README の登録コマンドのパスが壊れていて（`raspberry-pi` の `` が消えていた）、タスクがスクリプトを見つけられなかったこと。タスクの `LastTaskResult` が大きな値（`4294770688`）なら、起動前に失敗している
- `Get-ScheduledTask` の `-TaskPath` は前後に `\` が必要（`'\MyTasks'`）。`Start-ScheduledTask` は末尾の `\` がなくても通るので、片方だけ試して安心しない
- この PC では、復帰が 3:00 ちょうどにならない（4〜11 分遅れる）。復帰タイマー自体は `\MyTasks\CopyRecordings` で正しく登録される（`powercfg /waketimers`）。復帰後は、`StartWhenAvailable` による取りこぼしの起動（履歴の ID 114 → 129）が復帰の約 6 分後に走る
- **取りこぼしの起動が働かない夜がある**: 2026-11-05 と 11-09 は、復帰（`ACPI Wake Alarm`）したのに `CopyRecordings` が起動せず、取りこぼしの通知（ID 114）も出なかった。起動した夜（11/06・07・08）と比べても、復帰の時刻・スリープの長さ・スリープの方法（どれも `Application API`）に違いはなかった。原因は未特定。対策として、復帰イベント（Power-Troubleshooter ID 1、`WakeSourceText = ACPI Wake Alarm`）の 2 分後に起動するトリガーを足す（docs/guide/setup-windows.md の「復帰イベントでも起動する」。足したあとの効果は未確認）
- 取りこぼしを調べるときの手順: ①履歴（`TaskScheduler/Operational`）で ID 129（起動）・114（取りこぼしの起動）を日ごとに並べる ②System ログの Power-Troubleshooter ID 1 で復帰の時刻と `WakeSourceText` を見る ③`powercfg /waketimers`（管理者）で次のタイマーが登録されているか見る。ログ（`copy-YYYYMMDD.log`）がない日は、スクリプトが動いていない（スリープの失敗ではない）
- `-WaitForEncode`: ①のあと、`<AMATSUKAZE_DIR>\data\Queue.xml` の `<State>Queue|Encoding</State>` の数と `AmatsukazeCLI` プロセスで「エンコード中」を判定し、60 秒おきに見て、空が 2 回続いたら先へ進む。待つあいだは `SetThreadExecutionState(ES_CONTINUOUS|ES_SYSTEM_REQUIRED)` で自動スリープを止める。`-MaxEncodeWaitHours`（12）で諦めたときは、スリープせずに終了する（エンコードを止めない）。`Queue.xml` が読めないときは「作業中」扱い。状態名（`Queue` `Encoding` `Complete` `Canceled`）は Amatsukaze のキューファイルから確認したもので、`Queue` と `Encoding` は実機の実行中の値を見ていない
- `Copy-Recordings.ps1 -EncodeAfter` は `Complete-Run` の中で、メトリクスを書いたあと・スリープ用タスクを起動する前に、子プロセス（`Add-EncodeTasks.ps1` は最後に `exit` するため）で実行する。`ok` / `failed` / `delete_stopped` のときだけ。結果は終了コードにもメトリクスにも影響しない
- スリープの直前（`-DelaySeconds` の後）に、復帰元をもう一度判定する（`Get-NotTimerWake`）。理由: 待機中に PC がスリープすると、このプロセスは凍り、次の復帰で再開して、起動時の判定のままスリープしてしまう。実際に 2026-11-14 に、Amatsukaze の「終了後の動作 = スリープ」（`AmatsukazeServer.xml` の `finishSetting`、`Action=Suspend` `Seconds=45`。`Kernel-Power` 187 の理由が `Application API`）が 03:27 にスリープさせ、13:37 に手動で起こすと、凍っていたタスクが 13:40 にスリープさせた。直近の復帰がタイマーでなければ（手動の復帰）スリープしない。Amatsukaze 側の終了後スリープは「何もしない」にする（docs/guide/setup-windows.md）
- Amatsukaze のサーバーはサービスではなく、ログインしたセッションの `AmatsukazeGUI.exe -l server`。サインアウト中や再起動後は動いていない（`AmatsukazeServerCLI.exe` を別途用意すれば可能性はあるが未検証）
- ②は補助。コンソールセッションでは `WTSINFO.LastInputTime` が 0 で取れない（`no input`）ので、ブロックしない扱い。取れるのはリモートデスクトップなど
- `SetSuspendState(false, false, false)`（第 1 引数 false = スリープ。休止ではない）。`rundll32 powrprof.dll,SetSuspendState` は引数の癖で休止になることがあるので使わない
- 判定にはメディア再生などの検出を含まない
- `-WhatIf`: 待たず、スリープもしない（復帰元の確認までは実際に行う）

## Register-Tasks.ps1

- 設定は `windows/tasks/tasks.psd1`（`.psd1` = PowerShell のデータファイル。`Import-PowerShellDataFile` で読む。コードは実行されず、コメントが書ける。5.1 でも動く）。`.example` をコミットし、実物は `.gitignore`（`encode-profiles.csv` と同じ扱い）。スクリプトのパスは `$PSScriptRoot` から作るので、設定にパスを書かない
- **「足す」のではなく「完成形を組み立てて比べる」。** 設定から `New-ScheduledTask` で完成形を作り、`Get-ScheduledTask` の結果と `Get-TaskSignature`（`name=value` の行の一覧）で比べる。同じなら何もしない。違えば `Register-ScheduledTask -Force` で置き換える。差分の追加ではないので、2 回実行しても同じになり、設定からスイッチを消せば消える
- 比べるのは、このスクリプトが決めている部分だけ（アクション、プリンシパル、設定の一部、トリガー）。Windows が自分で入れる値（登録日時、トリガーの開始日など）は含めない。**比べる項目を増やす（設定に新しい項目を足す）ときは、`Get-TaskSignature` にも足す**。足し忘れると、その項目を変えても `[unchanged]` になる
- トリガーの種類は `Daily` と `WakeEvent`（`MSFT_TaskEventTrigger`。復帰元の `WakeSourceText` で絞る）。種類を増やすときは、`Import-TaskConfig`（検証）・`New-DesiredTask`（組み立て）・`Get-TaskSignature`（比較）の 3 か所を直す
- 設定の検証は厳しくしてある（未知のキーはエラー）。キー名の打ち間違いが黙って無視されないようにするため
- タスクの `Principal` は SYSTEM・最上位の権限で固定（今のタスクはすべてそうなので設定にしていない）
- 設定にないタスク（例: `\MyTasks\` の別のタスク）は触らない。削除もしない
- 検証した範囲（管理者権限なしで）: ①5.1 と 7 の `-WhatIf` ②設定の誤り（未知のキー、時刻の形式、スクリプトがない、`RestartCount` だけ、など）が分かるメッセージで止まる ③**現在のユーザーで使い捨てのタスクを登録して読み戻し**、2 回登録しても差分が 0 で、引数を変えると差分が出る（SYSTEM は管理者権限が要るので、プリンシパルだけ差し替えた）。実機でしか確かめられないもの: SYSTEM での登録そのもの、`WakeToRun`、復帰イベントでの実際の起動

## Upload-Encoded.ps1

- **台帳（`uploaded.txt`）が正。Pi の一覧では「上げるべきか」を決めない。** Pi は視聴済みのファイルを消す（`roles/plex` の `plex-cleanup`）ので、「Pi にないから上げる」と書くと、消されたファイルを毎日上げ直す。Pi の一覧は、アップロード後の検証と、すでにあるファイルの検出にだけ使う
- 台帳へ記録するのは、アップロード後に Pi の一覧で同じ名前・同じサイズを確かめたあと。途中で落ちても、記録のないファイルは次の実行でやり直す（SFTPGo はアトミックにアップロードする。同じ名前があると失敗するので、上書きの失敗は「別のサイズ」として報告する）
- `-MinAgeMinutes` は、エンコード中のファイルを上げないための保険。`Sleep-Computer.ps1` は、キューが空になったあとに `0` で呼ぶ（最後のファイルの更新が直前でも上げるため）
- `Sleep-Computer.ps1 -UploadAfterEncode` は子プロセスで実行する（`Add-EncodeTasks.ps1` と同じ理由: スクリプトが `exit` で終わる）。失敗してもスリープの判定は変えない。実行中は `KeepAwake` で Windows の自動スリープを止める
- メトリクスは出していない。アップロードの失敗を Grafana で通知したくなったら、`Copy-Recordings.ps1` の `Write-Metrics` と同じ形で `.prom` を書き、Alloy の設定とアラート（Terraform）を同じ PR で足す

## 検証の方法（手元でできること）

- モックサーバー: SFTPGo の `GET /api/v2/user/token`（Basic 認証）、`/api/v2/user/dirs?path=`（`name`・`size`・`mode` の配列。ディレクトリは `mode` に 2147483648 のビット）、`/api/v2/user/files?path=`（本体）、EPGStation の `GET /api/recording`（`total`・`records`）を返す小さな HTTP サーバー。ポートを分けて「録画中」「接続不可」「認証エラー」を作る
- `copy_recordings_exit_reason` の 7 通りを、5.1 と 7 の両方で実行して `.prom` とログを見る
- Alloy: `windows/CLAUDE.md` の検証の手順
- 実機でしか確かめられないもの: Alloy の導入、タイマー復帰後のスリープ、SYSTEM としての `.env.ps1` の読み込み
