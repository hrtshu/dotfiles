#!/bin/sh
# cmd-relay-mac-receiver.sh — cmd-relay の Mac 側受け口 (macOS, SSH forced command)
#
# 概要:
#   home-server の cmd-relay から SSH forced command で起動され、標準入力で
#   受け取ったジョブ指定 (JSON) のショートカットを `shortcuts run` で実行し、
#   結果を標準出力へ JSON 1行で返す。設計の正本は DESIGN.md (同フォルダ)。
#
# 入出力:
#   - 引数と SSH_ORIGINAL_COMMAND は見ない (forced command で固定される前提。
#     署名口 sign-shortcut.sh と同じ作法)
#   - stdin: リクエスト JSON。形式は
#       {"job_id": "任意の文字列 (任意)", "command": "ショートカット名",
#        "input": <ショートカットへの入力 (任意)>}
#     input の渡し方: 文字列ならそのまま、JSON 値ならコンパクトな JSON
#     テキストにして、shortcuts run の標準入力へ渡す。省略 / null は空入力
#   - stdout: レスポンス JSON 1行専用。ログはスクリプトと同じディレクトリの
#     receiver.log と stderr にだけ書く
#       {"version":1,"job_id":"...","status":"succeeded","exit_code":0,
#        "output":"ショートカットの標準出力"}
#     status は succeeded / failed / not_started のいずれか。
#     not_started は「実行が始まらなかった」ことが確定した失敗で、理由を
#     reason に入れる (not_in_allowlist / shortcut_not_found /
#     invalid_request / allowlist_missing / shortcuts_unavailable / busy)。
#     failed は実行開始後の失敗で、exit_code と stderr 抜粋 (detail) を入れる
#
# 終了コード: 0=succeeded / 10=not_started / 11=failed / 70=受け口自体の異常
#             (レスポンス JSON を返せなかった場合を含む)
#
# 前提: 実行ユーザーで iCloud にサインイン済みで、`shortcuts run` が単体で
#   通ること。SSH セッション (非 GUI) から通るかは実機確認が要る (DESIGN.md)。
#
# 固定パラメータ (変更はこのファイル内だけ):
#   リクエスト上限 64 KiB (cmd-relay の本文上限に合わせる) /
#   実行タイムアウト 180 秒 / ロック待ち上限 120 秒 / 出力上限 32 KiB

set -u

# ---- 固定パラメータ (ここだけが設定面) ----
MAX_REQUEST_BYTES=65536     # リクエスト JSON の上限
RUN_TIMEOUT=180             # shortcuts run の上限秒数
LOCK_WAIT=120               # ロック待ち上限秒数
MAX_OUTPUT_BYTES=32768      # レスポンスへ載せる標準出力の上限

SHORTCUTS_BIN="${CMD_MAC_RECEIVER_SHORTCUTS_BIN:-/usr/bin/shortcuts}"
PYTHON3_BIN="${CMD_MAC_RECEIVER_PYTHON3_BIN:-/usr/bin/python3}"
SHASUM_BIN="${CMD_MAC_RECEIVER_SHASUM_BIN:-/usr/bin/shasum}"

BASE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ALLOWLIST_FILE="$BASE_DIR/allowlist.txt"
LOG_FILE="$BASE_DIR/receiver.log"
LOCK_DIR="$BASE_DIR/.receiver.lock"

WORK_DIR=""
LOCKED=0
JOB_ID=""

log() {
  # ログはファイル + stderr のみ。stdout には絶対に書かない。
  line="$(date '+%Y-%m-%dT%H:%M:%S%z') $1"
  printf '%s\n' "$line" >> "$LOG_FILE" 2>/dev/null || true
  printf '%s\n' "$line" >&2
}

cleanup() {
  [ -n "$WORK_DIR" ] && rm -rf "$WORK_DIR"
  if [ "$LOCKED" = "1" ]; then
    rm -f "$LOCK_DIR/pid" 2>/dev/null
    rmdir "$LOCK_DIR" 2>/dev/null
  fi
  return 0
}
trap cleanup EXIT
trap 'cleanup; exit 129' HUP
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

# レスポンス JSON を stdout へ1行で出す。
#   $1=status $2=exit_code (空なら null) $3=reason (空なら省略)
#   $4=output のファイル (空なら空文字列) $5=detail のファイル (空なら省略)
emit_response() {
  "$PYTHON3_BIN" - "$1" "$2" "$3" "$4" "$5" "$JOB_ID" "$MAX_OUTPUT_BYTES" <<'PYEOF'
import json
import sys

status, exit_code, reason, output_path, detail_path, job_id, max_out = (
    sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5],
    sys.argv[6], int(sys.argv[7]))

resp = {"version": 1}
if job_id:
    resp["job_id"] = job_id
resp["status"] = status
resp["exit_code"] = int(exit_code) if exit_code != "" else None
if reason:
    resp["reason"] = reason
output = ""
truncated = False
if output_path:
    with open(output_path, "rb") as f:
        raw = f.read(max_out + 1)
    if len(raw) > max_out:
        truncated = True
        raw = raw[:max_out]
    output = raw.decode("utf-8", errors="replace")
resp["output"] = output
if truncated:
    resp["output_truncated"] = True
if detail_path:
    with open(detail_path, "rb") as f:
        detail = f.read(512).decode("utf-8", errors="replace").strip()
    if detail:
        resp["detail"] = detail
sys.stdout.write(json.dumps(resp, ensure_ascii=False, separators=(",", ":")) + "\n")
PYEOF
}

# レスポンスを出して終了する。
#   $1=status $2=終了コード $3=exit_code $4=reason $5=outputファイル $6=detailファイル
respond() {
  if emit_response "$1" "$3" "$4" "$5" "$6"; then
    log "result status=$1 reason=${4:-} job_id=${JOB_ID:-}"
    exit "$2"
  fi
  # python3 が使えず JSON を組み立てられない場合は、固定語彙だけで
  # 最小のレスポンスを手組みする (status と reason は固定文字列のみ)
  log "NG emit_response failed status=$1"
  printf '{"version":1,"status":"%s","exit_code":null,"reason":"%s","output":""}\n' "$1" "${4:-receiver_error}"
  exit 70
}

fail_not_started() { respond "not_started" 10 "" "$1" "" ""; }
fail_failed() { respond "failed" 11 "$1" "$2" "$3" "$4"; }

# ---- ロック (同時実行を直列化する。署名口 sign-shortcut.sh と同じ方式) ----
# 保持者が死んでいるロック、および PID 記録の無いまま古くなったロックは
# stale として奪う (回線切断等で cleanup が走らずに残ったロックで
# 恒常的に詰まらないため)。
lock_is_stale() {
  stale_pid=""
  [ -f "$LOCK_DIR/pid" ] && stale_pid=$(cat "$LOCK_DIR/pid" 2>/dev/null)
  if [ -n "$stale_pid" ]; then
    kill -0 "$stale_pid" 2>/dev/null && return 1
    return 0
  fi
  [ -n "$(find "$LOCK_DIR" -maxdepth 0 -mmin +2 2>/dev/null)" ]
}

waited=0
while ! mkdir "$LOCK_DIR" 2>/dev/null; do
  if lock_is_stale; then
    log "stealing stale lock"
    rm -f "$LOCK_DIR/pid" 2>/dev/null
    rmdir "$LOCK_DIR" 2>/dev/null || rm -rf "$LOCK_DIR"
    continue
  fi
  if [ "$waited" -ge "$LOCK_WAIT" ]; then
    # 別ジョブの実行中。このジョブは始まっていないので not_started で返す
    fail_not_started "busy"
  fi
  sleep 2
  waited=$((waited + 2))
done
LOCKED=1
echo $$ > "$LOCK_DIR/pid"

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/cmd-relay-receiver.XXXXXX") \
  || { log "NG mktemp failed"; exit 70; }
REQ_FILE="$WORK_DIR/request.json"

# ---- stdin を上限付きで受ける (上限+1 バイトで打ち切って検出) ----
head -c $((MAX_REQUEST_BYTES + 1)) > "$REQ_FILE"
req_size=$(wc -c < "$REQ_FILE" | tr -d ' ')
[ "$req_size" -gt 0 ] || fail_not_started "invalid_request"
[ "$req_size" -le "$MAX_REQUEST_BYTES" ] || fail_not_started "invalid_request"
req_hash=$("$SHASUM_BIN" -a 256 "$REQ_FILE" | awk '{print $1}')

# ---- リクエスト JSON の検証と分解 ----
# command / job_id / 入力 (shortcuts へ渡すバイト列) をファイルへ書き出す。
# input が文字列ならそのまま、それ以外の JSON 値ならコンパクトな JSON
# テキスト、省略 / null なら空にする。
if ! "$PYTHON3_BIN" - "$REQ_FILE" "$WORK_DIR" <<'PYEOF'
import json
import sys

req_path, work = sys.argv[1], sys.argv[2]
try:
    with open(req_path, "rb") as f:
        req = json.loads(f.read().decode("utf-8"))
    if not isinstance(req, dict):
        raise ValueError("request must be a JSON object")
    command = req.get("command")
    if not isinstance(command, str) or not command:
        raise ValueError("command missing or not a string")
    if "\n" in command or "\r" in command:
        raise ValueError("command must not contain newlines")
    job_id = req.get("job_id")
    if job_id is not None and not isinstance(job_id, str):
        raise ValueError("job_id must be a string")
    inp = req.get("input")
    if isinstance(inp, str):
        payload = inp
    elif inp is None:
        payload = ""
    else:
        payload = json.dumps(inp, ensure_ascii=False, separators=(",", ":"))
    with open(work + "/command.txt", "w", encoding="utf-8") as f:
        f.write(command)
    with open(work + "/job_id.txt", "w", encoding="utf-8") as f:
        f.write(job_id or "")
    with open(work + "/input.txt", "w", encoding="utf-8") as f:
        f.write(payload)
except Exception as e:
    sys.stderr.write("invalid request: %s\n" % e)
    sys.exit(1)
PYEOF
then
  fail_not_started "invalid_request"
fi

COMMAND=$(cat "$WORK_DIR/command.txt")
JOB_ID=$(cat "$WORK_DIR/job_id.txt")
log "request job_id=${JOB_ID:-} command=$COMMAND req_bytes=$req_size req_sha256=$req_hash"

# ---- Mac 側の許可リスト (fail-closed) ----
# サーバー側 allowlist とは別に、Mac で実行してよいものだけをここにも持つ。
# リスト外は実行せず not_started を返す (サーバー側が iPhone へ
# フォールバックできる)。
if [ ! -f "$ALLOWLIST_FILE" ]; then
  log "NG allowlist missing: $ALLOWLIST_FILE"
  fail_not_started "allowlist_missing"
fi
if ! grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$ALLOWLIST_FILE" \
    | grep -Fxq -- "$COMMAND"; then
  fail_not_started "not_in_allowlist"
fi

# ---- ショートカットの存在確認 (実行開始前の失敗を区別する) ----
if ! "$SHORTCUTS_BIN" list > "$WORK_DIR/list.txt" 2> "$WORK_DIR/list.stderr"; then
  # shortcuts 自体が使えない状態で、対象はまだ始まっていない
  fail_not_started "shortcuts_unavailable"
fi
if ! grep -Fxq -- "$COMMAND" "$WORK_DIR/list.txt"; then
  fail_not_started "shortcut_not_found"
fi

# ---- 実行 (バックグラウンド実行 + ウォッチドッグでタイムアウト) ----
"$SHORTCUTS_BIN" run "$COMMAND" \
  < "$WORK_DIR/input.txt" \
  > "$WORK_DIR/output.txt" 2> "$WORK_DIR/run.stderr" &
run_pid=$!
elapsed=0
while kill -0 "$run_pid" 2>/dev/null; do
  if [ "$elapsed" -ge "$RUN_TIMEOUT" ]; then
    kill "$run_pid" 2>/dev/null
    wait "$run_pid" 2>/dev/null
    log "NG timeout after ${RUN_TIMEOUT}s command=$COMMAND"
    fail_failed "" "timeout" "$WORK_DIR/output.txt" "$WORK_DIR/run.stderr"
  fi
  sleep 1
  elapsed=$((elapsed + 1))
done
wait "$run_pid"
run_rc=$?

if [ "$run_rc" -ne 0 ]; then
  fail_failed "$run_rc" "shortcut_failed" "$WORK_DIR/output.txt" "$WORK_DIR/run.stderr"
fi

respond "succeeded" 0 "0" "" "$WORK_DIR/output.txt" ""
