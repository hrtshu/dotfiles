#!/bin/sh
# run_tests.sh — cmd-relay-mac-receiver.sh のスタブテスト (VM 上で実行する)
#
# 受け口スクリプトとテスト用 allowlist を一時ディレクトリへコピーし、
# `shortcuts` のスタブを差して、正常系・許可外・存在しないショートカット・
# 実行失敗・不正リクエスト・入力透過を検証する。
# Mac 実機は使わない (shortcuts の実物はスタブに置き換わる)。

set -u

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
RECEIVER="$SCRIPT_DIR/../cmd-relay-mac-receiver.sh"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/cmd-relay-receiver-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

# 受け口一式をコピーし、テスト用 allowlist に差し替える
cp "$RECEIVER" "$TMP/cmd-relay-mac-receiver.sh"
chmod +x "$TMP/cmd-relay-mac-receiver.sh"
cat > "$TMP/allowlist.txt" <<'EOF'
タスク新規作成
テスト失敗
存在しないショートカット
EOF

# スタブを `shortcuts` として配置し、受け口へ差す
mkdir -p "$TMP/bin"
cp "$SCRIPT_DIR/stub-shortcuts.sh" "$TMP/bin/shortcuts"
chmod +x "$TMP/bin/shortcuts"
export CMD_MAC_RECEIVER_SHORTCUTS_BIN="$TMP/bin/shortcuts"

PASS=0
FAIL=0

# 1ケース実行: $1=ケース名 $2=リクエスト (stdin へ渡す文字列)
# 結果は $RESP (stdout) と $RC (終了コード)、入力保存先は $CAPTURE
run_case() {
  CAPTURE="$TMP/capture.bin"
  rm -f "$CAPTURE"
  RESP=$(printf '%s' "$2" | STUB_CAPTURE="$CAPTURE" "$TMP/cmd-relay-mac-receiver.sh" 2> "$TMP/stderr.log")
  RC=$?
}

check() {
  # $1=説明 $2=期待どおりなら 0
  if [ "$2" -eq 0 ]; then
    PASS=$((PASS + 1))
    echo "ok - $1"
  else
    FAIL=$((FAIL + 1))
    echo "FAIL - $1"
    echo "  resp: $RESP"
    echo "  rc: $RC"
  fi
}

contains() { printf '%s' "$RESP" | grep -q -- "$1"; }
captured_is() { [ -f "$CAPTURE" ] && [ "$(cat "$CAPTURE")" = "$1" ]; }

# 1. 正常系 (JSON オブジェクト入力の透過)
run_case "normal" '{"job_id":"test1","command":"タスク新規作成","input":{"name":"買い物","priority":"高"}}'
contains '"status":"succeeded"'; check "正常系: status=succeeded" $?
contains '"exit_code":0'; check "正常系: exit_code=0" $?
contains 'stub-output:タスク新規作成'; check "正常系: 標準出力が返る" $?
[ "$RC" -eq 0 ]; check "正常系: 終了コード0" $?
captured_is '{"name":"買い物","priority":"高"}'; check "正常系: 入力JSONがそのまま標準入力へ渡る" $?

# 2. 許可リスト外 (fail-closed で not_started、実行されない)
run_case "not-allowed" '{"job_id":"test2","command":"電気を消して","input":{}}'
contains '"status":"not_started"'; check "許可外: status=not_started" $?
contains '"reason":"not_in_allowlist"'; check "許可外: reason=not_in_allowlist" $?
[ "$RC" -eq 10 ]; check "許可外: 終了コード10" $?
[ ! -f "$CAPTURE" ]; check "許可外: shortcuts run が呼ばれていない" $?

# 3. 許可リストにあるが存在しないショートカット
run_case "not-found" '{"job_id":"test3","command":"存在しないショートカット"}'
contains '"status":"not_started"'; check "不存在: status=not_started" $?
contains '"reason":"shortcut_not_found"'; check "不存在: reason=shortcut_not_found" $?
[ "$RC" -eq 10 ]; check "不存在: 終了コード10" $?

# 4. 文字列入力はそのまま渡る
run_case "string-input" '{"job_id":"test4","command":"タスク新規作成","input":"そのまま文字列"}'
contains '"status":"succeeded"'; check "文字列入力: status=succeeded" $?
captured_is 'そのまま文字列'; check "文字列入力: 標準入力へそのまま渡る" $?

# 5. 入力なし (省略) は空入力で実行される
run_case "no-input" '{"job_id":"test5","command":"タスク新規作成"}'
contains '"status":"succeeded"'; check "入力省略: status=succeeded" $?
captured_is ''; check "入力省略: 標準入力は空" $?

# 6. 実行の失敗 (終了コードと detail が返る)
run_case "run-failure" '{"job_id":"test6","command":"テスト失敗","input":{}}'
contains '"status":"failed"'; check "実行失敗: status=failed" $?
contains '"exit_code":3'; check "実行失敗: exit_code=3" $?
contains '"reason":"shortcut_failed"'; check "実行失敗: reason=shortcut_failed" $?
contains 'stub failure detail'; check "実行失敗: stderr 抜粋 (detail) が返る" $?
[ "$RC" -eq 11 ]; check "実行失敗: 終了コード11" $?

# 7. 不正なリクエスト JSON
run_case "invalid" 'not json'
contains '"status":"not_started"'; check "不正JSON: status=not_started" $?
contains '"reason":"invalid_request"'; check "不正JSON: reason=invalid_request" $?
[ "$RC" -eq 10 ]; check "不正JSON: 終了コード10" $?

# 8. command が無いリクエスト
run_case "no-command" '{"job_id":"test8","input":{}}'
contains '"reason":"invalid_request"'; check "command欠落: reason=invalid_request" $?

echo "---"
echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
