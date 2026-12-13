#!/bin/sh
# sign-shortcut.sh — .shortcut 署名スクリプト (macOS)
#
# 概要:
#   stdin で受け取った未署名 .shortcut を `shortcuts sign --mode anyone` で
#   署名し、署名済みを stdout へ返す。
#
# 入出力:
#   - 引数は受け付けない (渡されても無視する)
#   - stdout は署名済みバイナリ専用。ログはスクリプトと同じディレクトリの
#     sign.log と stderr にだけ書く
#   - ログとロック (.sign.lock) はスクリプトと同じディレクトリに置く
#
# 前提: 実行ユーザーで iCloud にサインイン済みで、
#   `shortcuts sign --mode anyone` が単体で通ること。
#
# 固定パラメータ (変更はこのファイル内だけ):
#   署名モード anyone / 入力上限 20 MiB / 署名タイムアウト 180 秒
#   全体タイムアウト 240 秒
#
# 全体ウォッチドッグ:
#   起動直後にウォッチドッグを張り、全体の実行時間が全体タイムアウトを
#   超えたらプロセスを SIGKILL で強制終了する。stdin 読み取りのように
#   個別のタイムアウトを持たない箇所で固まっても、死んだプロセスが
#   保持していたロックは次回実行時に stale として奪われるため、
#   詰まりが恒常化しない。強制終了時は終了処理が走らず終了コードを
#   残せないため、sign.log には起動時の "watchdog armed" の行だけが
#   残り、OK / NG の行が無いことで発動を判別できる。
#
# 終了コード: 0=成功 / 2=入力不正 / 3=入力がplistでない / 4=ロック取得失敗
#             5=署名失敗 / 6=タイムアウト / 7=出力検証失敗
#             全体タイムアウト時は SIGKILL で終了し、終了コードは無い

set -u

# ---- 固定パラメータ (ここだけが設定面) ----
MAX_BYTES=20971520          # 入力上限 20 MiB
SIGN_TIMEOUT=180            # shortcuts sign の上限秒数
LOCK_WAIT=120               # ロック待ち上限秒数
TOTAL_TIMEOUT=240           # 全体の実行時間上限秒数 (ウォッチドッグ)
MODE="anyone"               # 署名モード固定

SHORTCUTS_BIN="${SHORTCUT_SIGN_SHORTCUTS_BIN:-/usr/bin/shortcuts}"
PLUTIL_BIN="${SHORTCUT_SIGN_PLUTIL_BIN:-/usr/bin/plutil}"
SHASUM_BIN="${SHORTCUT_SIGN_SHASUM_BIN:-/usr/bin/shasum}"

BASE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
LOG_FILE="$BASE_DIR/sign.log"
LOCK_DIR="$BASE_DIR/.sign.lock"

WORK_DIR=""
LOCKED=0
WATCHDOG_PID=""

log() {
  # ログはファイル + stderr のみ。stdout には絶対に書かない。
  line="$(date '+%Y-%m-%dT%H:%M:%S%z') $1"
  printf '%s\n' "$line" >> "$LOG_FILE" 2>/dev/null || true
  printf '%s\n' "$line" >&2
}

cleanup() {
  if [ -n "$WATCHDOG_PID" ]; then
    kill "$WATCHDOG_PID" 2>/dev/null
    WATCHDOG_PID=""
  fi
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

# ---- 全体ウォッチドッグ ----
# どこで固まっても全体タイムアウトで必ず死ぬようにする。サブシェル内の
# $$ は起動したシェル自身の PID を指すため、そこへ SIGKILL を送る。
# 正常終了時は cleanup がウォッチドッグを止める。
# ウォッチドッグの標準入出力は /dev/null へ逃がす。掴んだままだと、
# SSH 経由の呼び出しで本体が終了してもチャネルが閉じず、呼び出し側が
# ウォッチドッグの終了まで返ってこない。
(
  sleep "$TOTAL_TIMEOUT"
  kill -9 $$ 2>/dev/null
) </dev/null >/dev/null 2>&1 &
WATCHDOG_PID=$!
log "watchdog armed pid=$WATCHDOG_PID total_timeout=${TOTAL_TIMEOUT}s"

fail() {
  code="$1"; msg="$2"
  log "NG code=$code $msg"
  exit "$code"
}

# ---- ロック (同時署名を直列化する。mkdir が原子的であることを利用) ----
# ロック保持者の PID を $LOCK_DIR/pid に記録する。保持者が死んでいるロック、
# および PID 記録の無いまま古くなったロックは stale として奪う
# (回線切断等で cleanup が走らずに残ったロックで恒常的に詰まらないため)。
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
    fail 4 "lock busy (手で消す場合は $LOCK_DIR を削除)"
  fi
  sleep 2
  waited=$((waited + 2))
done
LOCKED=1
echo $$ > "$LOCK_DIR/pid"

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/shortcut-sign.XXXXXX") || fail 2 "mktemp failed"
IN_FILE="$WORK_DIR/in.shortcut"
OUT_FILE="$WORK_DIR/out.shortcut"

# ---- stdin を上限付きで受ける (上限+1 バイトで打ち切って検出) ----
head -c $((MAX_BYTES + 1)) > "$IN_FILE"
in_size=$(wc -c < "$IN_FILE" | tr -d ' ')
[ "$in_size" -gt 0 ] || fail 2 "empty input"
[ "$in_size" -le "$MAX_BYTES" ] || fail 2 "input too large: $in_size bytes (limit $MAX_BYTES)"

# ---- 入力検証: plist として読めること ----
"$PLUTIL_BIN" -lint "$IN_FILE" >/dev/null 2>&1 || fail 3 "input is not a valid plist"

in_hash=$("$SHASUM_BIN" -a 256 "$IN_FILE" | awk '{print $1}')

# ---- 署名 (バックグラウンド実行 + ウォッチドッグでタイムアウト) ----
"$SHORTCUTS_BIN" sign --mode "$MODE" --input "$IN_FILE" --output "$OUT_FILE" 2>"$WORK_DIR/sign.stderr" &
sign_pid=$!
elapsed=0
while kill -0 "$sign_pid" 2>/dev/null; do
  if [ "$elapsed" -ge "$SIGN_TIMEOUT" ]; then
    kill "$sign_pid" 2>/dev/null
    wait "$sign_pid" 2>/dev/null
    fail 6 "shortcuts sign timeout after ${SIGN_TIMEOUT}s in_sha256=$in_hash"
  fi
  sleep 2
  elapsed=$((elapsed + 2))
done
wait "$sign_pid"
sign_rc=$?
if [ "$sign_rc" -ne 0 ]; then
  detail=$(head -c 300 "$WORK_DIR/sign.stderr" | tr '\n' ' ')
  fail 5 "shortcuts sign rc=$sign_rc in_sha256=$in_hash detail=$detail"
fi

# ---- 出力検証: 存在・非ゼロ・AEA1 ヘッダ ----
[ -s "$OUT_FILE" ] || fail 7 "signed output missing or empty"
magic=$(head -c 4 "$OUT_FILE")
[ "$magic" = "AEA1" ] || fail 7 "signed output lacks AEA1 header (got: $magic)"
out_size=$(wc -c < "$OUT_FILE" | tr -d ' ')
out_hash=$("$SHASUM_BIN" -a 256 "$OUT_FILE" | awk '{print $1}')

# ---- 成功時のみ stdout へ返す ----
cat "$OUT_FILE"
log "OK in_bytes=$in_size out_bytes=$out_size in_sha256=$in_hash out_sha256=$out_hash"
exit 0
