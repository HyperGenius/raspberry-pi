# Windows PC 側のスクリプト（scripts/・windows/）

導入と設定の手順は [guide/setup-windows.md](../guide/setup-windows.md)。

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

`Install-Alloy.ps1` の動作:

- `<データフォルダ>\alloy\config.alloy`（`windows\alloy\config.alloy.tmpl` から作る）と `<データフォルダ>\alloy\grafana-cloud-token` を書く。このフォルダは SYSTEM と Administrators だけが読める
- Alloy が未導入なら、GitHub の公式リリース（既定 `1.20.1`。Pi と同じ）をダウンロードし、`SHA256SUMS` で検証してからサイレントインストールする（サービス `Alloy`、LocalSystem、匿名の利用統計は無効）。導入済みなら設定を書き直してサービスを再起動するだけで、バージョンは変えない
- `alloy validate` で設定を検証し、Grafana Cloud への送信が始まるのを確認する（2 分待って 401 などで送れなければ失敗にする）
- 何度実行してもよい（トークンや URL を変えたときも再実行する）

## タスクスケジューラへの登録（scripts/Register-Tasks.ps1）

- **何度実行しても同じ結果になる。** 設定ファイルから完成形のタスクを組み立てて、登録済みのタスクと比べる。同じなら何もせず（`[unchanged]`）、違えば差分を表示して置き換える（`[update]`）、なければ作る（`[create]`）。設定ファイルが唯一の定義なので、変えたいときは設定ファイルを直して再実行する（スイッチを消せば、タスクからも消える）
- 設定ファイルにないタスクは触らない（削除もしない）。登録済みのタスクを置き換えるので、タスクスケジューラの画面で手で変えた設定は戻る（無効にしたタスクも有効に戻る）。実行中のタスクは止めない

## 実行後にスリープへ戻す（`-SleepAfter` / scripts/Sleep-Computer.ps1）

`WakeToRun` で 3:00 に起こした PC を、終わったらスリープに戻す。`Copy-Recordings.ps1` 自身がスリープすると、スリープ中はプロセスが止まったままになり、次の 3:00 に前回のタスクがまだ実行中とみなされて起動しない。そのため、スリープ専用のタスク `\MyTasks\SleepAfterCopy` を別に登録し、`-SleepAfter` を付けると実行の最後にそのタスクを起動する。

- スリープするのは、**直近の復帰がタイマー（RTC のアラーム）によるもの**のとき（システムログの Power-Troubleshooter ID 1 の「スリープ状態の解除元」が `Wake Alarm` または `Timer`、または `MyTasks\CopyRecordings` タスクの名前を含む。8 時間以内）だけ。すでに起きていた PC や、自分で起こした PC（電源ボタン・キーボード・Wi-Fi など）はそのままにする。タスク以外のタイマーで起きた場合も同じ扱いになる
- 起こしたタスクの後でも、Alloy が最後のログとメトリクスを送れるよう、既定で 120 秒待ってからスリープする（`-DelaySeconds`）
- キーボード・マウスの入力が `-MinIdleMinutes`（既定 10）以内なら、スリープしない（リモートデスクトップなど入力時刻が取れるセッションだけ。コンソールのセッションでは取れないことが多く、3:00 に起こされた後で使い始めた場合はスリープすることがある）
- 録画中でスキップした実行（`reason="recording"`）では起動しない。タスクの再試行（10 分おき）が走るため。再試行が尽きた場合は起きたままになる（Windows 既定のスリープ設定に任せる）
- 判定とスリープの結果は、同じログに `sleep:` 付きの行で残る（`Started as ...` → `Not sleeping: ...` / `Going to sleep`）。`Started as ...` の行すら出ないときは、タスクが起動していない（タスクの「前回の実行結果」を見る）。途中で失敗したときは `Failed at line N: ...` が出る

## 復帰イベントでも起動する（取りこぼし対策）

毎日 3:00 のトリガー（`WakeToRun` + `StartWhenAvailable`）だけだと、PC は復帰したのにタスクが起動しない夜がある（2026-11-05 と 11-09 に発生。「復帰したが取りこぼしの実行が働かない」ように見える。原因は未特定）。復帰の 2 分後にも起動するトリガーを足しておく。タイマー（`ACPI Wake Alarm`）で起きたときだけ動くので、電源ボタンなどで起こしたときは動かない。取りこぼし起動と重なっても `MultipleInstances = IgnoreNew` で二重実行されず、同名・同サイズはスキップするので、2 回走っても害はない。

## 録画をエンコードキューに登録する（scripts/Add-EncodeTasks.ps1）

録画フォルダ（既定 `E:\RaspberryPi_recorded`）の `*.m2ts` を、ファイル名に含まれるキーで選んだプロファイルで Amatsukaze（`AmatsukazeAddTask.exe`）に登録する。キーに合わないファイルはスキップ（ログに警告）。登録済みのファイルは `<データ>\submitted.txt`（既定 `%ProgramData%\EncodeRecordings`）に名前とサイズを記録し、再実行しても二重に登録しない（`--no-move` で元ファイルが残るため）。

流れ: `CopyRecordings`（コピー）→ `Add-EncodeTasks.ps1`（キューへ登録）→ `SleepAfterCopy` を起動 → エンコードが終わるまで待つ → スリープ。

- `-EncodeAfter` は、コピーの処理が終わったとき（`ok` / `failed` / `delete_stopped`）だけ実行する。録画中・設定や認証のエラーでは実行しない。結果はコピーのログに 1 行出るだけで、終了コードやメトリクスは変わらない。登録の詳細は `encode-YYYYMMDD.log`
- `-WaitForEncode` は、`<AMATSUKAZE_DIR>\data\Queue.xml` に状態が `Queue` / `Encoding` の項目がなく、`AmatsukazeCLI.exe` も動いていない状態が 60 秒おきに 2 回続くまで待つ。待っているあいだは Windows に自動スリープしないよう要求する。`-MaxEncodeWaitHours`（既定 12）を過ぎたら、スリープせずに起きたままにする（エンコードを途中で止めない）。待ちの経過は `copy-YYYYMMDD.log` の `sleep:` の行に出る
- ログは `<データ>\logs\encode-YYYYMMDD.log`（30 日で削除）。終了コードは、設定の誤りか登録に失敗したファイルがあれば 1、キーに合わないファイルのスキップだけなら 0
- プロファイル名は Amatsukaze 側の名前と完全に一致させる（大文字小文字も）

## エンコード済みを Pi のライブラリへアップロードする（scripts/Upload-Encoded.ps1）

`ENCODE_OUTPUT_DIR` の `*.mp4` / `*.mkv`（`UPLOAD_EXTENSIONS`）を、SFTPGo の REST API で Pi の `/encoded`（`SFTPGO_UPLOAD_DIR`。ライブラリの置き場所は[ライブラリの置き場所](sftpgo.md#ライブラリの置き場所library_dir)を参照）にアップロードする。ディレクトリ構成は保つ。Pi のライブラリは Plex が配信し、視聴済みは Pi が削除する（`roles/plex` の `plex-cleanup`）ので、**PC のマスターは残る**。

| 環境変数 | 必須 | 内容 |
|---|---|---|
| `SFTPGO_BASE_URL` / `SFTPGO_USER` / `SFTPGO_PASSWORD` | ○ | `Copy-Recordings.ps1` と同じ。ユーザーは `/encoded` に `upload` と `create_dirs` が必要（`encoder`） |
| `ENCODE_OUTPUT_DIR` | ○ | `Add-EncodeTasks.ps1` と同じ（エンコード済みの保存先） |
| `SFTPGO_UPLOAD_DIR` | | アップロード先（既定 `/encoded`） |
| `UPLOAD_EXTENSIONS` | | 対象の拡張子（カンマ区切り、既定 `.mp4,.mkv`） |
| `UPLOAD_ENCODED_DATA_DIR` | | ログと台帳のフォルダ（既定 `%ProgramData%\UploadEncoded`） |

- **アップロード済みの台帳**（`<データ>\uploaded.txt`、`相対パス|サイズ`）を PC 側に持つ。台帳にあるファイルは、Pi から消えても二度とアップロードしない（Pi が視聴済みを消すので、Pi の中身では判断できない）。もう一度上げたいファイルは、その行を消す
- アップロード後に Pi の一覧で名前とサイズを確かめてから、台帳に記録する。失敗したファイルは記録せず、次の実行でやり直す。Pi にすでに同じ名前・同じサイズのファイルがあれば、アップロードせずに記録する。同じ名前で違うサイズなら、上書きせずに失敗にする（`encoder` に上書きの権限はない）
- 更新から `-MinAgeMinutes`（既定 10）以内のファイルは、エンコード中かもしれないので次の実行に回す。`Sleep-Computer.ps1 -UploadAfterEncode` は、キューが空になってから実行するので `0` を渡す
- ログは `<データ>\logs\upload-YYYYMMDD.log`（30 日で削除）。終了コードは、設定・認証のエラーか失敗したファイルがあれば 1。メトリクスは出していない（失敗はログで確認する）
