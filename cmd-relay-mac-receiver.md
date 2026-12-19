# cmd-relay-mac-receiver.sh — cmd-relay の Mac 側受け口

home-server の cmd-relay から SSH forced command で起動され、標準入力で受け取ったジョブ指定（JSON）のショートカットを `shortcuts run` で実行し、結果を標準出力へ JSON 1行で返すスクリプト。ポーリング等の常駐はしない。

## 設置

`install` 実行時に以下へ配置される（シンボリックリンク）。

| リポジトリ内のファイル | 配置先 |
| --- | --- |
| `cmd-relay-mac-receiver.sh` | `~/.local/bin/cmd-relay-mac-receiver.sh`（700） |
| `cmd-relay-mac-receiver-allowlist.txt` | `~/.local/bin/allowlist.txt` |

受け口は自分の置かれたディレクトリを基準に `allowlist.txt`、`receiver.log`、ロック（`.receiver.lock`）を参照・作成するため、上記の配置が前提になる。

前提: 実行ユーザーで iCloud にサインイン済みで、`shortcuts run` が通ること。依存は macOS 標準の `/usr/bin/shortcuts`、`/usr/bin/python3`、`/usr/bin/shasum`（パスは環境変数 `CMD_MAC_RECEIVER_SHORTCUTS_BIN` / `CMD_MAC_RECEIVER_PYTHON3_BIN` / `CMD_MAC_RECEIVER_SHASUM_BIN` で差し替え可能）。

## authorized_keys の形

専用鍵を1本作り（署名用鍵とは分ける）、Mac の `~/.ssh/authorized_keys` へ以下の形で1行追記する。`command=` で実行を固定し、`restrict` でポート転送等を止め、`from=` で接続元を home-server の tailnet アドレスに絞る。

```text
command="$HOME/.local/bin/ssh-forced-log-wrapper.sh $HOME/.local/bin/cmd-relay-mac-receiver.sh",from="<home-server の tailnet アドレス>",restrict ssh-ed25519 AAAA…（公開鍵）
```

（`command=` のパスは、sshd がユーザーのシェル経由で実行するため `$HOME` が展開される。展開されない環境では絶対パスに置き換えること）

接続記録は `ssh-forced-log-wrapper.sh` が残し、受け口自身も `receiver.log` に、入力本文を残さず長さと SHA-256 ハッシュ＋結果だけを記録する。

## 入出力

- 引数と `SSH_ORIGINAL_COMMAND` は見ない（forced command で固定される前提。署名口 sign-shortcut.sh と同じ作法）
- stdin: リクエスト JSON 1文書（上限 64 KiB）
- stdout: レスポンス JSON 1行専用。ログは `receiver.log` と stderr にだけ書く

### リクエスト

```json
{"job_id":"ff9ed7b1398792f3","command":"タスク新規作成","input":{"name":"…","due_date":"12:00"}}
```

| キー | 必須 | 内容 |
| --- | --- | --- |
| `command` | ○ | ショートカット名。改行を含むものは不正として弾く |
| `input` | 任意 | ショートカットへの入力。文字列ならそのまま、それ以外の JSON 値ならコンパクトな JSON テキストにして `shortcuts run` の標準入力へ渡す。省略 / null は空入力 |
| `job_id` | 任意 | 呼び出し側 job の ID。ログとレスポンスへのエコーにだけ使い、意味は解釈しない |

### レスポンス

成功:

```json
{"version":1,"job_id":"ff9ed7b1398792f3","status":"succeeded","exit_code":0,"output":"ショートカットの標準出力"}
```

失敗（実行開始前）:

```json
{"version":1,"job_id":"…","status":"not_started","exit_code":null,"reason":"not_in_allowlist","output":""}
```

失敗（実行開始後）:

```json
{"version":1,"job_id":"…","status":"failed","exit_code":3,"reason":"shortcut_failed","output":"","detail":"stderr の抜粋（最大512バイト）"}
```

- `status` は `succeeded` / `failed` / `not_started` の3値で、cmd-relay の attempt の outcome にそのまま対応する
- `output` は上限 32 KiB。超えた分は切り捨て、`output_truncated: true` を付ける
- スクリプトの終了コードも意味を持つ（0=succeeded / 10=not_started / 11=failed / 70=受け口自体の異常）。ただし判定の正本はレスポンス JSON で、終了コードは JSON が読めなかった場合の補助

### not_started の reason 一覧

いずれも「対象ショートカットが実行されていない」ことが確定している失敗。

| reason | 意味 |
| --- | --- |
| `invalid_request` | リクエストが JSON でない、64 KiB 超、`command` が無い・改行を含む |
| `allowlist_missing` | `allowlist.txt` が無い（受け口の設定不備） |
| `not_in_allowlist` | Mac 側 allowlist に無いコマンド |
| `shortcut_not_found` | allowlist にはあるが `shortcuts list` に無い |
| `shortcuts_unavailable` | `shortcuts list` 自体が失敗した |
| `busy` | ロック待ち上限（120秒）を超えた（別ジョブの実行中） |

### failed の reason 一覧

| reason | 意味 |
| --- | --- |
| `shortcut_failed` | `shortcuts run` が非ゼロで終了。`exit_code` と `detail`（stderr 抜粋）付き |
| `timeout` | 実行タイムアウト（180秒）でプロセスを止めた。部分的に実行された可能性があるため failed 側に倒す |

## 許可リスト（allowlist.txt）

サーバー側 allowlist とは別に、Mac で実行してよいものだけを1行1件で持つ（fail-closed: ここに無いものは実行せず `not_started` を返す）。同時実行はロックで直列化し、ロックが取れなければ `busy`（not_started）を返す。

## 呼び出し側での失敗の解釈

| 状況 | attempt の outcome | iPhone フォールバック |
| --- | --- | --- |
| SSH 接続自体が失敗（到達不可・鍵不一致・ConnectTimeout） | `not_started` | 可（実行されていないことが確定） |
| レスポンスが `not_started` | `not_started` | 可 |
| レスポンスが `failed` | `failed` | 不可（実行開始後の失敗） |
| レスポンスが `succeeded` | `succeeded` | ― |
| SSH は繋がったがレスポンス JSON が無い / 壊れている、読み取りタイムアウト | `unknown` | 不可（実行済みの可能性を否定できないため、安全側に倒す） |

## 固定パラメータ

変更はスクリプト内だけが設定面。リクエスト上限 64 KiB / 実行タイムアウト 180 秒 / ロック待ち上限 120 秒 / 出力上限 32 KiB。

## テスト

`tests/run_tests.sh` が `shortcuts` のスタブ（`tests/stub-shortcuts.sh`）を差して検証する（正常系・許可外・存在しないショートカット・実行失敗・不正リクエスト・入力透過）。Mac 実機は使わない。

## 未確認点

- SSH セッション（非 GUI）から `shortcuts run` が TCC 許可や実行確認ダイアログで失敗しないかは、配置後に home-server から実際に叩いて、レスポンス JSON と実行結果の実物の両方で確認する必要がある
- `shortcuts list` の所要時間（毎回実行前に呼ぶ設計のため、ショートカット数が多いと遅い可能性がある）
