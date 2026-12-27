# 記事の埋め込み（roles/rss_embedding）

実行・確認・復元の手順は [guide/rss.md](../guide/rss.md#記事の埋め込みrss-embedding)。

FreshRSS の記事とラベルを毎日取り出し、タイトルと本文の埋め込み（文の意味を表すベクトル）を計算して、FreshRSS とは別の DB に貯める。👍 / 👎 から個人用フィルタを作るための土台で、学習やスコアの計算はまだしない。`freshrss` グループのホストに適用する。

| 構成 | 内容 |
|---|---|
| `/opt/rss-embedding/build/` | イメージのビルドに使うファイル。モデルもイメージに入れる |
| `/etc/rss-embedding/api-password` | FreshRSS の API のパスワード（`root` の `0600`）。標準入力でコンテナに渡す |
| `/etc/systemd/system/rss-embedding.{service,timer}` | 記事とラベルの取り込みと、埋め込みの計算（毎日） |
| `/etc/systemd/system/rss-embedding-backup.service` | DB のバックアップ。`rss-embedding.service` が成功すると続けて動く。`RequiresMountsFor` で USB のマウントを待つ |
| Docker の volume `rss_embedding_data` | DB（`rss.sqlite`）。SD カードの p3 |
| `rss_embedding_backup_dir`（既定 `/mnt/data/rss-embedding-backup`） | バックアップ（`root` の `0700`） |

| 変数 | 既定 | 内容 |
|---|---|---|
| `rss_embedding_model` / `rss_embedding_model_revision` / `rss_embedding_model_files` | [`intfloat/multilingual-e5-small`](https://huggingface.co/intfloat/multilingual-e5-small) の 8 bit 量子化版 | モデル（384 次元、日本語・英語に対応）。リビジョンとチェックサムで固定する |
| `rss_embedding_base_image` | `python:3.13-slim-trixie@sha256:…` | ベースのイメージ |
| `rss_embedding_schedule` | `*-*-* 05:20:00` | 実行する時刻（systemd の `OnCalendar`。5 分以内のランダムな遅れがある） |
| `rss_embedding_threads` / `rss_embedding_cpu_shares` | `2` / `128` | 計算に使うスレッドの数と、CPU の配分の重み（録画・エンコードに譲る） |
| `rss_embedding_memory_limit_mb` | `1024` | メモリの上限（MiB）。超えるとこの処理だけが失敗する |
| `rss_embedding_backup_keep` | `14` | 残すバックアップの世代の数 |

- FreshRSS からは API で読むだけで、何も書き込まない。毎回すべての記事を読み、新しいものと内容の変わったものだけを保存・計算する。途中で止まっても、次の実行で続きから計算する
- ラベルは名前のまま保存するので、増やしても設定は要らない。付け替えと取り消しは次の実行で反映される。ただし、カテゴリと同じ名前のラベルは API で区別できないため失敗する
- **FreshRSS から消えた記事は、ラベルごと DB に残る**（保持期間を過ぎたもの、フィードを解除したもの）
- 本文がリンクだけの記事（Hacker News など）は「本文なし」（`body` が `NULL`）として、タイトルの埋め込みだけを計算する。モデルの上限（512 トークン）を超える本文は先頭だけを使い、`truncated` を `1` にする
- モデルを変えると、すべての記事を計算し直す。前のモデルの埋め込みも `model` 列で区別して残る
- メモリの上限は、プロセスの側（`RLIMIT_DATA`）でかける。Raspberry Pi OS は既定でメモリの cgroup が無効で、`docker run --memory` が効かないため
- ONNX Runtime は既定で利用状況を Microsoft に送るので、止めている（`ORT_DISABLE_TELEMETRY`）
- 単独で実行する場合は `--tags rss_embedding`。FreshRSS の API のパスワードを変えたときは、`freshrss` と一緒に実行する
- `embeddings.vector` は float32（リトルエンディアン）× 384 で、長さは 1 に正規化してある（内積がコサイン類似度になる）。表の定義は `roles/rss_embedding/files/rss-embedding` を見る。

## 運用規約

- `docker volume rm rss_embedding_data` を実行しない（FreshRSS から消えた記事とラベルは、作り直せない）
- 設定やスクリプトを変えるとイメージのタグが変わる。古いイメージは `docker image ls local/rss-embedding` で確かめ、`docker image rm` で消す
