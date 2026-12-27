# scripts/

`ConvertTo-Speech.ps1` へのテキストの渡し方。導入は [setup-windows.md](../docs/guide/setup-windows.md#テキストを音声にする)、検証の結果と実装は [windows-tts.md](../docs/spec/windows-tts.md)、ほかのスクリプトの仕様は [windows-scripts.md](../docs/spec/windows-scripts.md) を参照。

## テキストの渡し方

文章そのものではなく、**テキストファイルのパス**を渡す。文字列を直接渡すことと、パイプで渡すことはできない。

- 文字コードは UTF-8（BOM はあってもなくてもよい）
- 1 ファイルが 1 つの音声になる。ファイル名は `summary.txt` → `summary.mp3`
- 出力先に同じ名前の音声があれば上書きする
- 空のファイルがあると、そこで止まる
- 記事の本文と生成した音声は、リポジトリの外に置く

## サンプル

リポジトリの直下で実行する。Windows PowerShell 5.1 と PowerShell 7 のどちらでも動く。

### 1. テキストを作って変換する

```powershell
New-Item -ItemType Directory -Force C:\work | Out-Null

@'
Raspberry Pi の Grafana を v12.1 に更新しました。
kubectl の実行時間は 250ms から 80ms に短くなっています。
'@ | Set-Content -Encoding UTF8 C:\work\summary.txt

.\scripts\ConvertTo-Speech.ps1 C:\work\summary.txt
```

`C:\work\summary.mp3` ができる（約 13 秒の音声）。

### 2. 複数のファイルを変換する

モデルの読み込み（約 12 秒）が 1 回で済むので、1 件ずつ実行するより速い。

```powershell
# ワイルドカード
.\scripts\ConvertTo-Speech.ps1 C:\work\*.txt -OutputDir C:\work\audio

# カンマで並べる
.\scripts\ConvertTo-Speech.ps1 C:\work\summary.txt, C:\work\second.txt -OutputDir C:\work\audio -Format opus
```

`powershell -File` で起動するときは、カンマで並べられない。ワイルドカードを使う。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ConvertTo-Speech.ps1 C:\work\*.txt -OutputDir C:\work\audio
```

### 3. 声をそろえる

気に入った音声を `-ReferenceWav` に渡すと、その声で読む。実在の人の声を、本人の同意なく使わない。

```powershell
.\scripts\ConvertTo-Speech.ps1 C:\work\*.txt -OutputDir C:\work\audio -ReferenceWav C:\work\voice.wav
```

## 主な引数

| 引数 | 既定 | 内容 |
|---|---|---|
| `-Path`（省略して先頭に書ける） | 必須 | テキストファイル。ワイルドカード可 |
| `-OutputDir` | 最初のテキストと同じフォルダ | 音声の出力先。なければ作る |
| `-Format` | `mp3` | `mp3`・`opus`・`wav` |
| `-Device` | `cuda` | `cpu` は音声の長さの約 3 倍の時間がかかる |
| `-Readings` | `windows\tts\readings.tsv` | 読み替えの辞書 |
| `-ReferenceWav` | なし | 声の見本にする音声 |

## 読み違いを直す

[readings.tsv](../windows/tts/readings.tsv) に `用語<TAB>読み` を 1 行足し、もう一度変換する。区切りはスペースではなくタブ、文字コードは UTF-8。

```text
kubectl	キューブコントロール
```

## 結果の見方

標準出力に、ファイルごとに JSON が 1 行出る（最初の 1 行はモデルの読み込み時間）。`output` が音声のパス、`audio_seconds` が音声の長さ、`elapsed_seconds` が合成にかかった時間。終了コードは、成功が 0、失敗が 1。
