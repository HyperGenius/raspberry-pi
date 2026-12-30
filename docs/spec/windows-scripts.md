# Windows PC 側のスクリプト（scripts/・windows/）

導入と設定の手順は [guide/setup-windows.md](../guide/setup-windows.md)。

| ファイル | 役割 |
|---|---|
| `Copy-Recordings.ps1` | SFTPGo（REST API）から録画を PC へコピー（`-DeleteAfterCopy` で移動）。ログとメトリクスを書く |
| `Add-EncodeTasks.ps1` | 録画フォルダの `*.m2ts` を、ファイル名のキーで選んだプロファイルで Amatsukaze のキューに登録（対応表は `windows/amatsukaze/encode-profiles.csv`）。ログは `<データ>\logs\encode-*.log`、登録済みは `submitted.txt` |
| `Upload-Encoded.ps1` | アーカイブ（`UPLOAD_SOURCE_DIR`）から、番組ごとの未視聴の上限と空き容量を守って SFTPGo の `/encoded`（Pi のライブラリ）に補充する |
| `Register-Tasks.ps1` | `windows/tasks/tasks.psd1`（`.example` をコピーして作る。Git 管理外）の定義どおりに `\MyTasks\CopyRecordings` と `\MyTasks\SleepAfterCopy` を登録する（管理者権限）。冪等。`-WhatIf` で差分だけ表示 |
| `Install-Alloy.ps1` | Grafana Alloy の導入と設定の配置（管理者権限） |
| `Sleep-Computer.ps1` | タスクに起こされた PC をスリープに戻す（`\MyTasks\SleepAfterCopy` タスクから起動） |
| `ConvertTo-Speech.ps1`・`irodori_tts.py` | テキストファイルを Irodori-TTS で音声にする（検証用。[windows-tts.md](windows-tts.md)） |
| `windows/tts/readings.tsv` | 音声合成の前に置き換える、用語と読みの対応表 |
| `windows/alloy/config.alloy.tmpl` | Alloy の設定のテンプレート |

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

`<データ>` は `COPY_RECORDINGS_DATA_DIR`（既定 `%ProgramData%\CopyRecordings`）。ダッシュボード・アラートは [grafana-cloud.md](grafana-cloud.md)。

## 録画データを PC へコピーする（scripts/Copy-Recordings.ps1）

SFTPGo の REST API から `SFTPGO_REMOTE_DIR`（既定 `/data`）を再帰的にたどり、ファイルを `RECORDINGS_DEST_DIR` へコピーする（ディレクトリ構成は保つ）。Windows PowerShell 5.1 と PowerShell 7 で動く。既定では取得元は読み取りだけで、削除・変更はしない。`-DeleteAfterCopy` を付けると、コピーできたファイルを取得元から削除する（移動）。

| 環境変数 | 必須 | 内容 |
|---|---|---|
| `SFTPGO_BASE_URL` | ○ | 例: `http://192.168.10.55:8080` |
| `SFTPGO_USER` / `SFTPGO_PASSWORD` | ○ | SFTPGo のユーザー（`genius` など。`-DeleteAfterCopy` では取得元に `delete` 権限のある `encoder`） |
| `RECORDINGS_DEST_DIR` | ○ | コピー先のフォルダ |
| `EPGSTATION_BASE_URL` | ○ | 録画中の確認先。例: `http://192.168.10.55:8888`（`-SkipRecordingCheck` を付けるなら不要） |
| `SFTPGO_REMOTE_DIR` | | コピー元（既定 `/data`。`encoder` で録画を移動するなら `/recorded`） |
| `COPY_RECORDINGS_DATA_DIR` | | ログとメトリクスのフォルダ（既定 `%ProgramData%\CopyRecordings`。[実行結果を Grafana Cloud に送る](#実行結果を-grafana-cloud-に送るscriptsinstall-alloyps1)を参照） |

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
- SFTPGo で削除した録画は、EPGStation の録画一覧にファイルのない録画として残る（許容している。[guide/sftpgo.md](../guide/sftpgo.md#apiブラウザwebdav-で使う) を参照）

### 実装（Copy-Recordings.ps1）

処理の順序: `.env.ps1` 読み込み → ログ・メトリクスのフォルダ準備 → 設定の確認 → EPGStation の録画確認 → 再帰コピー（必要なら 1 ファイルずつ削除）→ `Complete-Run`。

- **終了は `Complete-Run <reason> <code>` だけ。** メトリクスを書き、`-SleepAfter` ならスリープ用タスクを起動してから `exit` する。`reason` は `ok` / `recording` / `config` / `epgstation` / `auth` / `failed` / `delete_stopped`（`exit_reason` ラベルにそのまま出る）
- 終了コードは `ok` だけ 0。`recording`（録画中でコピーしなかった）も 1 にしている: タスクの再試行（`-RestartCount 3`、10 分おき）を動かすため
- `copy_recordings_last_success_timestamp_seconds` は、前回の `.prom` から正規表現で引き継ぐ（失敗や `recording` で 0 に戻さない）。「未実行」と「成功が続いていない」を別に判定できる
- `.prom` は一時ファイル（`.tmp`）に書いて `Move-Item -Force`。windows_exporter が書きかけを読まない。`.tmp` は textfile に拾われない
- ログの 1 行は `<ISO 8601 の時刻> <INFO|WARN|ERROR> <メッセージ>`。Alloy の `loki.process` が先頭を正規表現で読んで時刻とレベルを取り出す（形式を変えたら `config.alloy.tmpl` も直す）。改行は ` | ` に置き換えて 1 行にする
- ログが書けない（フォルダを作れない）ときは、コピーは続け、ログとメトリクスだけ諦める（警告を出す）。メトリクスはログが使えるときだけ書く
- `-DeleteAfterCopy` は削除の直前に毎回 EPGStation を確認する。ここを緩めない（録画中のファイルを消す）
- `-WhatIf` では、ログとメトリクスを書かず、スリープ用タスクも起動しない
- `Copy-Recordings.ps1 -EncodeAfter` は `Complete-Run` の中で、メトリクスを書いたあと・スリープ用タスクを起動する前に、子プロセス（`Add-EncodeTasks.ps1` は最後に `exit` するため）で実行する。`ok` / `failed` / `delete_stopped` のときだけ。結果は終了コードにもメトリクスにも影響しない

## 実行結果を Grafana Cloud に送る（scripts/Install-Alloy.ps1）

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

### 実装（Install-Alloy.ps1）

- 手順: 管理者の確認 → `.env.ps1` → データ・`alloy` フォルダ作成（`icacls` で SYSTEM と Administrators のみ。SID 指定なので表示言語に依存しない）→ トークンと `config.alloy` を書く → 未導入ならダウンロード（`SHA256SUMS` で検証）してサイレントインストール → `alloy validate` → サービス再起動 → `127.0.0.1:12345/metrics` の `prometheus_remote_storage_samples_total` − `..._failed_total` が 0 より大きくなるまで最大 2 分待つ
- `<データフォルダ>\alloy\config.alloy` は `windows\alloy\config.alloy.tmpl` から作る。トークンは `<データフォルダ>\alloy\grafana-cloud-token` に書く
- 導入するのは GitHub の公式リリース（既定 `1.20.1`。Pi と同じ）。インストーラの引数は `/S` `/CONFIG="<path>"` `/DISABLEREPORTING=yes`（匿名の利用統計は無効）。サービス名は `Alloy`、LocalSystem
- 何度実行してもよい（トークンや URL を変えたときも再実行する）。導入済み（サービス `Alloy` がある）なら、設定を書き直してサービスを再起動するだけで、バージョンは変えない（上げるときは手でアンインストールしてから `-AlloyVersion` を付けて実行する）
- 401 などで送れなければ失敗にする。送信確認で見ているのは Alloy 自身のメトリクス。`copy_recordings_*` が届くかは、`Copy-Recordings.ps1` を 1 回実行して約 1 分後に Explore で確かめる

## タスクスケジューラへの登録（scripts/Register-Tasks.ps1）

- **何度実行しても同じ結果になる。** 設定ファイルから完成形のタスクを組み立てて、登録済みのタスクと比べる。同じなら何もせず（`[unchanged]`）、違えば差分を表示して置き換える（`[update]`）、なければ作る（`[create]`）。設定ファイルが唯一の定義なので、変えたいときは設定ファイルを直して再実行する（スイッチを消せば、タスクからも消える）
- 設定ファイルにないタスクは触らない（削除もしない）。登録済みのタスクを置き換えるので、タスクスケジューラの画面で手で変えた設定は戻る（無効にしたタスクも有効に戻る）。実行中のタスクは止めない

### 実装（Register-Tasks.ps1）

- 設定は `windows/tasks/tasks.psd1`（`.psd1` = PowerShell のデータファイル。`Import-PowerShellDataFile` で読む。コードは実行されず、コメントが書ける。5.1 でも動く）。`.example` をコミットし、実物は `.gitignore`（`encode-profiles.csv` と同じ扱い）。スクリプトのパスは `$PSScriptRoot` から作るので、設定にパスを書かない
- **「足す」のではなく「完成形を組み立てて比べる」。** 設定から `New-ScheduledTask` で完成形を作り、`Get-ScheduledTask` の結果と `Get-TaskSignature`（`name=value` の行の一覧）で比べる。同じなら何もしない。違えば `Register-ScheduledTask -Force` で置き換える。差分の追加ではないので、2 回実行しても同じになり、設定からスイッチを消せば消える
- 比べるのは、このスクリプトが決めている部分だけ（アクション、プリンシパル、設定の一部、トリガー）。Windows が自分で入れる値（登録日時、トリガーの開始日など）は含めない。**比べる項目を増やす（設定に新しい項目を足す）ときは、`Get-TaskSignature` にも足す**。足し忘れると、その項目を変えても `[unchanged]` になる
- トリガーの種類は `Daily` と `WakeEvent`（`MSFT_TaskEventTrigger`。復帰元の `WakeSourceText` で絞る）。種類を増やすときは、`Import-TaskConfig`（検証）・`New-DesiredTask`（組み立て）・`Get-TaskSignature`（比較）の 3 か所を直す
- 設定の検証は厳しくしてある（未知のキーはエラー）。キー名の打ち間違いが黙って無視されないようにするため
- タスクの `Principal` は SYSTEM・最上位の権限で固定（今のタスクはすべてそうなので設定にしていない）
- 検証した範囲（管理者権限なしで）: ①5.1 と 7 の `-WhatIf` ②設定の誤り（未知のキー、時刻の形式、スクリプトがない、`RestartCount` だけ、など）が分かるメッセージで止まる ③**現在のユーザーで使い捨てのタスクを登録して読み戻し**、2 回登録しても差分が 0 で、引数を変えると差分が出る（SYSTEM は管理者権限が要るので、プリンシパルだけ差し替えた）。実機でしか確かめられないもの: SYSTEM での登録そのもの、`WakeToRun`、復帰イベントでの実際の起動

## 実行後にスリープへ戻す（`-SleepAfter` / scripts/Sleep-Computer.ps1）

`WakeToRun` で 3:00 に起こした PC を、終わったらスリープに戻す。`Copy-Recordings.ps1` 自身がスリープすると、スリープ中はプロセスが止まったままになり、次の 3:00 に前回のタスクがまだ実行中とみなされて起動しない。そのため、スリープ専用のタスク `\MyTasks\SleepAfterCopy` を別に登録し、`-SleepAfter` を付けると実行の最後にそのタスクを起動する。

- スリープするのは、**直近の復帰がタイマー（RTC のアラーム）によるもの**のとき（システムログの Power-Troubleshooter ID 1 の「スリープ状態の解除元」が `Wake Alarm` または `Timer`、または `MyTasks\CopyRecordings` タスクの名前を含む。8 時間以内）だけ。すでに起きていた PC や、自分で起こした PC（電源ボタン・キーボード・Wi-Fi など）はそのままにする。タスク以外のタイマーで起きた場合も同じ扱いになる
- 起こしたタスクの後でも、Alloy が最後のログとメトリクスを送れるよう、既定で 120 秒待ってからスリープする（`-DelaySeconds`）
- キーボード・マウスの入力が `-MinIdleMinutes`（既定 10）以内なら、スリープしない（リモートデスクトップなど入力時刻が取れるセッションだけ。コンソールのセッションでは取れないことが多く、3:00 に起こされた後で使い始めた場合はスリープすることがある）
- 録画中でスキップした実行（`reason="recording"`）では起動しない。タスクの再試行（10 分おき）が走るため。再試行が尽きた場合は起きたままになる（Windows 既定のスリープ設定に任せる）
- 判定とスリープの結果は、同じログに `sleep:` 付きの行で残る（`Started as ...` → `Not sleeping: ...` / `Going to sleep`）。`Started as ...` の行すら出ないときは、タスクが起動していない（タスクの「前回の実行結果」を見る）。途中で失敗したときは `Failed at line N: ...` が出る

### 実装（Sleep-Computer.ps1）

- 実機で確認済み（2026-11-06 3:00）: タイマー復帰 → コピー → `sleep: Started as SYSTEM` → 120 秒待つ → `Going to sleep` → スリープ。それまでの 2 回（11/03・11/04）スリープしなかった原因は、当時の README の登録コマンドのパスが壊れていて（`raspberry-pi` の `\r` が消えていた）、タスクがスクリプトを見つけられなかったこと。タスクの `LastTaskResult` が大きな値（`4294770688`）なら、起動前に失敗している
- `Get-ScheduledTask` の `-TaskPath` は前後に `\` が必要（`'\MyTasks'`）。`Start-ScheduledTask` は末尾の `\` がなくても通るので、片方だけ試して安心しない
- この PC では、復帰が 3:00 ちょうどにならない（4〜11 分遅れる）。復帰タイマー自体は `\MyTasks\CopyRecordings` で正しく登録される（`powercfg /waketimers`）。復帰後は、`StartWhenAvailable` による取りこぼしの起動（履歴の ID 114 → 129）が復帰の約 6 分後に走る
- **取りこぼしの起動が働かない夜がある**: 2026-11-05 と 11-09 は、復帰（`ACPI Wake Alarm`）したのに `CopyRecordings` が起動せず、取りこぼしの通知（ID 114）も出なかった。起動した夜（11/06・07・08）と比べても、復帰の時刻・スリープの長さ・スリープの方法（どれも `Application API`）に違いはなかった。原因は未特定。対策として、復帰イベント（Power-Troubleshooter ID 1、`WakeSourceText = ACPI Wake Alarm`）の 2 分後に起動するトリガーを足す（[setup-windows.md](../guide/setup-windows.md#復帰イベントでも起動する)。足したあとの効果は未確認）
- 取りこぼしを調べるときの手順: ①履歴（`TaskScheduler/Operational`）で ID 129（起動）・114（取りこぼしの起動）を日ごとに並べる ②System ログの Power-Troubleshooter ID 1 で復帰の時刻と `WakeSourceText` を見る ③`powercfg /waketimers`（管理者）で次のタイマーが登録されているか見る。ログ（`copy-YYYYMMDD.log`）がない日は、スクリプトが動いていない（スリープの失敗ではない）
- `-WaitForEncode`: 起動時の復帰元の確認のあと、`<AMATSUKAZE_DIR>\data\Queue.xml` の `<State>Queue|Encoding</State>` の数と `AmatsukazeCLI` プロセスで「エンコード中」を判定し、60 秒おきに見て、空が 2 回続いたら先へ進む。待つあいだは `SetThreadExecutionState(ES_CONTINUOUS|ES_SYSTEM_REQUIRED)` で自動スリープを止める。`-MaxEncodeWaitHours`（12）で諦めたときは、スリープせずに終了する（エンコードを止めない）。`Queue.xml` が読めないときは「作業中」扱い。状態名（`Queue` `Encoding` `Complete` `Canceled`）は Amatsukaze のキューファイルから確認したもので、`Queue` と `Encoding` は実機の実行中の値を見ていない
- スリープの直前（`-DelaySeconds` の後）に、復帰元をもう一度判定する（`Get-NotTimerWake`）。理由: 待機中に PC がスリープすると、このプロセスは凍り、次の復帰で再開して、起動時の判定のままスリープしてしまう。実際に 2026-11-14 に、Amatsukaze の「終了後の動作 = スリープ」（`AmatsukazeServer.xml` の `finishSetting`、`Action=Suspend` `Seconds=45`。`Kernel-Power` 187 の理由が `Application API`）が 03:27 にスリープさせ、13:37 に手動で起こすと、凍っていたタスクが 13:40 にスリープさせた。直近の復帰がタイマーでなければ（手動の復帰）スリープしない。Amatsukaze 側の終了後スリープは「何もしない」にする（[setup-windows.md](../guide/setup-windows.md#録画をエンコードキューに登録する)）
- Amatsukaze のサーバーはサービスではなく、ログインしたセッションの `AmatsukazeGUI.exe -l server`。サインアウト中や再起動後は動いていない（`AmatsukazeServerCLI.exe` を別途用意すれば可能性はあるが未検証）
- `SetSuspendState(false, false, false)`（第 1 引数 false = スリープ。休止ではない）。`rundll32 powrprof.dll,SetSuspendState` は引数の癖で休止になることがあるので使わない
- 判定にはメディア再生などの検出を含まない
- 復帰元の判定（`-WakeSourcePattern`、既定 `Wake Alarm|Timer`）は、イベントの文言に頼る。この PC のタイマー復帰は `Device -ACPI Wake Alarm`（RTC のアラーム）で、**タスク名は出ない**。文言が合わなくても、`NT TASK\<タスクパス>` を含めばタイマー復帰とみなす。電源ボタンや Wi-Fi（`Device -Intel(R) Wi-Fi ...`）の復帰は「スリープしない」と判定されることまで確認済み。8 時間は `-MaxWakeAgeHours`
- 入力（`-MinIdleMinutes`）の確認は補助。コンソールセッションでは `WTSINFO.LastInputTime` が 0 で取れない（`no input`）ので、ブロックしない扱い
- `-WhatIf` でも、復帰元の確認までは実際に行う

## 復帰イベントでも起動する（取りこぼし対策）

毎日 3:00 のトリガー（`WakeToRun` + `StartWhenAvailable`）だけだと、PC は復帰したのにタスクが起動しない夜がある（2026-11-05 と 11-09 に発生。「復帰したが取りこぼしの実行が働かない」ように見える。原因は未特定）。復帰の 2 分後にも起動するトリガーを足しておく。タイマー（`ACPI Wake Alarm`）で起きたときだけ動くので、電源ボタンなどで起こしたときは動かない。取りこぼし起動と重なっても `MultipleInstances = IgnoreNew` で二重実行されず、同名・同サイズはスキップするので、2 回走っても害はない。

## 録画をエンコードキューに登録する（scripts/Add-EncodeTasks.ps1）

録画フォルダ（既定 `E:\RaspberryPi_recorded`）の `*.m2ts` を、ファイル名に含まれるキーで選んだプロファイルで Amatsukaze（`AmatsukazeAddTask.exe`）に登録する。キーに合わないファイルはスキップ（ログに警告）。登録済みのファイルは `<データ>\submitted.txt`（既定 `%ProgramData%\EncodeRecordings`）に名前とサイズを記録し、再実行しても二重に登録しない（`--no-move` で元ファイルが残るため）。

流れ: `CopyRecordings`（コピー）→ `Add-EncodeTasks.ps1`（キューへ登録）→ `SleepAfterCopy` を起動 → エンコードが終わるまで待つ → スリープ。

- `-EncodeAfter` は、コピーの処理が終わったとき（`ok` / `failed` / `delete_stopped`）だけ実行する。録画中・設定や認証のエラーでは実行しない。結果はコピーのログに 1 行出るだけで、終了コードやメトリクスは変わらない。登録の詳細は `encode-YYYYMMDD.log`
- `-WaitForEncode` は、`<AMATSUKAZE_DIR>\data\Queue.xml` に状態が `Queue` / `Encoding` の項目がなく、`AmatsukazeCLI.exe` も動いていない状態が 60 秒おきに 2 回続くまで待つ。待っているあいだは Windows に自動スリープしないよう要求する。`-MaxEncodeWaitHours`（既定 12）を過ぎたら、スリープせずに起きたままにする（エンコードを途中で止めない）。待ちの経過は `copy-YYYYMMDD.log` の `sleep:` の行に出る
- ログは `<データ>\logs\encode-YYYYMMDD.log`（30 日で削除）。終了コードは、設定の誤りか登録に失敗したファイルがあれば 1、キーに合わないファイルのスキップだけなら 0
- プロファイル名は Amatsukaze 側の名前と完全に一致させる（大文字小文字も）

## アーカイブから Pi のライブラリへ補充する（scripts/Upload-Encoded.ps1）

`UPLOAD_SOURCE_DIR`（番組ごとのフォルダに整理したアーカイブ）から、番組ごとに Pi の未視聴が `UPLOAD_MAX_UNWATCHED` 件になるまで、古い順に SFTPGo の REST API で Pi の `/encoded`（置き場所は[ライブラリの置き場所](sftpgo.md#ライブラリの置き場所library_dir)）へ送る。Pi は視聴済みを削除する（`roles/plex` の `plex-cleanup`）ので、見た分だけ次が補充される。**PC のマスターは残る**。

| 環境変数 | 必須 | 内容 |
|---|---|---|
| `SFTPGO_BASE_URL` / `SFTPGO_USER` / `SFTPGO_PASSWORD` | ○ | `Copy-Recordings.ps1` と同じ。`/encoded` に `upload` と `create_dirs`、`/status` に `download` が必要（`encoder`） |
| `UPLOAD_SOURCE_DIR` | ○ | アーカイブ。直下のフォルダを番組とみなす（直下のファイルは対象外） |
| `UPLOAD_MAX_UNWATCHED` | | 番組ごとの未視聴の上限（既定 10） |
| `UPLOAD_MIN_FREE_PERCENT` | | 送ったあとに残す空き容量（既定 15%。空き容量のアラートの 10% より手前で止める） |
| `UPLOAD_INCLUDE_SUBFOLDERS` | | `1` なら番組フォルダのサブフォルダも送る（既定 `0`） |
| `UPLOAD_EXCLUDE_FILE` | | 除外リスト（既定 `windows\library\exclude.txt`。なければ除外なし。指定したのにファイルがなければ失敗） |
| `SFTPGO_UPLOAD_DIR` | | アップロード先（既定 `/encoded`） |
| `UPLOAD_EXTENSIONS` | | 対象の拡張子（カンマ区切り、既定 `.mp4,.mkv`） |
| `UPLOAD_STATUS_PATH` / `UPLOAD_STATUS_MAX_AGE_HOURS` | | ライブラリの状態の JSON（既定 `/status/library-status.json`）と、使える古さ（既定 3 時間） |
| `UPLOAD_ENCODED_DATA_DIR` | | ログと台帳のフォルダ（既定 `%ProgramData%\UploadEncoded`） |

- **未視聴の数え方**: Pi の番組フォルダにある対象の拡張子のファイルのうち、[ライブラリの状態](plex.md#ライブラリの状態を-pc-に渡すplex-library-status)の `watched` にないもの。Plex がまだスキャンしていないファイルも未視聴と数える。視聴済みで、まだ消えていない（猶予期間中の）ファイルは数えない
- すでに上限を超えている番組には送らないだけで、Pi からは何も消さない
- **順番**: ファイル名の先頭の日付（`yyyyMMdd`）の古い順。日付のないファイルは最後
- **サブフォルダ**（年別など）のファイルは、既定では送らない。`UPLOAD_INCLUDE_SUBFOLDERS=1` なら送り、Pi では番組フォルダの直下に置く。どちらでも、すでに Pi にあるものは台帳に記録する
- **空き容量**: JSON の空き容量から、JSON が書かれた後に増えた分とこの実行で送った分を引き、次の 1 件を送ると下限を割るなら、その実行を終える（警告をログに出す。終了コードは 0）
- **除外リスト**: 1 行に `番組フォルダ名`（番組ごと）か `番組フォルダ名/文字列`（ファイル名に文字列を含むもの）。UTF-8。アーカイブにないフォルダ名は警告する
- JSON を読めない・古いときは、何も送らずに終了コード 1
- **アップロード済みの台帳**（`<データ>\uploaded.txt`、`番組/ファイル名|サイズ`）を PC 側に持つ。台帳にあるファイルは、Pi から消えても二度とアップロードしない。もう一度上げたいファイルは、その行を消す。Pi にすでに同じ名前・同じサイズのファイルがあれば、上限に達している番組や除外中の番組でも台帳に記録する（除外を外したときに、見て消えたファイルを送り直さない）
- アップロード後に Pi の一覧で名前とサイズを確かめてから、台帳に記録する。失敗したファイルは記録せず、次の実行でやり直す。同じ名前で違うサイズなら、上書きせずに失敗にする（`encoder` に上書きの権限はない）
- 更新から `-MinAgeMinutes`（既定 10）以内のファイルは、書き込み中かもしれないので次の実行に回す。`Sleep-Computer.ps1 -UploadAfterEncode` は `0` を渡す
- ログは `<データ>\logs\upload-YYYYMMDD.log`（30 日で削除）。終了コードは、設定・認証・JSON のエラーか失敗したファイルがあれば 1。メトリクスは出していない（失敗はログで確認する）

### 実装（Upload-Encoded.ps1）

- **台帳（`uploaded.txt`）が正。Pi の一覧では「上げるべきか」を決めない。** Pi は視聴済みのファイルを消す（`roles/plex` の `plex-cleanup`）ので、「Pi にないから上げる」と書くと、消されたファイルを毎日上げ直す。Pi の一覧は、未視聴の件数、アップロード後の検証、すでにあるファイルの検出に使う
- `Sleep-Computer.ps1 -UploadAfterEncode` は子プロセスで実行する（`Add-EncodeTasks.ps1` と同じ理由: スクリプトが `exit` で終わる）。失敗してもスリープの判定は変えない。実行中は `KeepAwake` で Windows の自動スリープを止める
- メトリクスは出していない。アップロードの失敗を Grafana で通知したくなったら、`Copy-Recordings.ps1` の `Write-Metrics` と同じ形で `.prom` を書き、Alloy の設定とアラート（Terraform）を同じ PR で足す
- 途中で落ちても、台帳に記録のないファイルは次の実行でやり直す（SFTPGo はアトミックにアップロードする）
