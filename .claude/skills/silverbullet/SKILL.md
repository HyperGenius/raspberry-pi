---
name: silverbullet
description: SilverBullet（LAN 内のメモ）のページを sb コマンドで探す・読む・作る・直す。「SilverBullet に書いて」「メモに残して」「inbox に置いて」と頼まれたとき、http://192.168.10.55:8082/ のページを渡されたとき、Issue を起票する前の整理やマイルストーンのメモを扱うときに使う。
---

# SilverBullet を sb で編集する

以下の例のスペースは `msbs-next`。これで足りる限り、`--help` やサーバーの構成を調べ直さない。Raspberry Pi に SSH してファイルを直接変えない。

- コマンドは `sb --space <スペース> ...`。見つからなければ `~/.local/bin/sb`
- パスはスペースからの相対で、`.md` まで書く。空白や日本語を含むパスは引用符で囲む
- 画面の URL は `http://192.168.10.55:8082/<スペース>/<.md を除いたパス>`（日本語は URL エンコードする）

## スペースを選ぶ

**スペース名はリポジトリ名に合わせる。** 作業中のリポジトリの名前は、フォルダ名ではなく（worktree では違う名前になる）、リモートの URL で確かめる。

```sh
basename -s .git "$(git remote get-url origin)"   # 例: msbs-next → --space msbs-next
sb space ls                                       # 登録済みのスペース
```

- ユーザーがスペースや URL を指定したら、それに従う
- リポジトリに関係しないメモは `memo` に置く
- 同じ名前のスペースが登録されていなければ、`memo` で代用せず、作成と登録をユーザーに頼む（下の手順書）

## 探す・読む

```sh
sb --space msbs-next fs ls -r --glob '*.md' --glob '!Library/**'   # 一覧（Library/ は付属のページ）
sb --space msbs-next search '語' --limit 5
sb --space msbs-next fs read 'inbox/名前.md'                       # --outline で見出し、--lines 10:30 で一部
```

## 新しく作る

同じ話題のページがないか、先に一覧で確かめる。本文はファイルに書いてから送る。

```sh
sb --space msbs-next fs write --create 'inbox/名前.md' --file /path/to/draft.md
```

## 直す

人も画面で編集するので、読んだ版を指定して、必要な箇所だけを変える。

```sh
sb --space msbs-next fs read 'inbox/名前.md' --json    # content と revision
sb --space msbs-next fs edit 'inbox/名前.md' --revision '"sha256:..."' --old '元の文' --new '新しい文'
```

- `revision` は、内側の二重引用符も含めてそのまま渡す
- `--old` は 1 か所だけに一致させる。空白と改行も区別する。`--new ''` で削除、`--dry-run` で差分だけを見る
- 追記は、最後の行を `--old` にし、その行と追記する文を `--new` にする
- 複数の箇所や長い文は、JSON で一度に渡す。1 つでも一致しなければ、何も変わらない

```sh
sb --space msbs-next fs edit 'inbox/名前.md' --revision '"sha256:..."' --file - <<'JSON'
{"edits":[{"old":"元の文1","new":"新しい文1"},{"old":"元の文2","new":"新しい文2"}]}
JSON
```

## 失敗したとき（終了コード）

| コード | 意味 | 対応 |
|---|---|---|
| 3 | ページがない | 一覧でパスを確かめる |
| 4 | 認証の失敗 | トークンの発行と登録をユーザーに頼む（下の手順書） |
| 5 | 版が違う | 人が編集している。読み直して、新しい内容に合わせて直す |
| 6 | `--old` が一致しない、または複数ある | 読み直して、前後の文を含める |
| 9 | 書き込みは済み。ページ内の Lua などに問題がある | 表示された問題を直す |

つながらないときは、LAN の外にいるか、サーバーが止まっている。

## 決まり

- 置き場所は、そのスペースに既にあるページに合わせる。決まっていなければ、書きかけは `inbox/`、終わったものと 30 日触っていないものは `archive/`
- `--overwrite` は使わない。削除（`fs rm`）は、頼まれたときだけ行う
- 秘密情報（パスワード、トークン、API キー）を書かない
- 使い捨てのメモの置き場所。決まったことは Issue か `docs/` に移し、ページにはリンクだけを残す。リポジトリからページへはリンクしない
- 書いた後は、画面の URL をユーザーに伝える

トークンの発行、バックアップ、復元は[手順書](https://github.com/HyperGenius/raspberry-pi/blob/main/docs/guide/silverbullet.md)を参照。
