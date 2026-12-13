#!/bin/sh
# ssh-forced-log-wrapper.sh — SSH forced command 用の汎用ログラッパー
#
# 役割:
#   authorized_keys の command= や sshd_config の ForceCommand で直接実コマンドを
#   指す代わりにこのスクリプトを挟み、「いつ・どこから・何を要求され・何を実行したか」
#   を1行ずつログに残してから、実コマンドを exec する。
#
# 使い方:
#   authorized_keys に次のように書く（実コマンドとその引数を後ろに続ける）。
#
#     command="/path/to/ssh-forced-log-wrapper.sh /path/to/real-command.sh arg1",restrict ssh-ed25519 AAAA...
#
#   sshd_config の ForceCommand から使う場合は、実コマンドを引数で渡せないため、
#   末尾の exec 行を実コマンドに書き換えたコピーを配置すること。
#
# ログ:
#   出力先は環境変数 SSH_FORCED_LOG_FILE で変更できる。
#   デフォルトは ~/.local/var/log/ssh-forced.log 。
#   形式はタブ区切り1行1レコード:
#     <ISO時刻>\tconn=<SSH_CONNECTION>\toriginal=<SSH_ORIGINAL_COMMAND>\texec=<実コマンドと引数>
#   original 内の改行はスペースに置換される（1行性を保つため）。
#   ログへの書き込みに失敗しても実コマンドの実行は止めない。
#
# 制約:
#   - stdout には一切書かない。stdin / stdout / stderr は実コマンドへそのまま通る
#     （バイナリの受け渡しにも使える）。終了コードは exec した実コマンドのものが返る
#   - ログは同じホスト・同じユーザーの管轄に置かれる前提の振り返り用記録であり、
#     改竄耐性はない
#   - 終了コードや実行時間は記録しない（exec で置き換わるため）。必要なら実コマンド側で測ること

set -u

if [ "$#" -eq 0 ]; then
    echo "usage: ssh-forced-log-wrapper.sh <command> [args...]" >&2
    exit 64
fi

LOG_FILE=${SSH_FORCED_LOG_FILE:-"$HOME/.local/var/log/ssh-forced.log"}

log_dir=$(dirname "$LOG_FILE")
if [ ! -d "$log_dir" ]; then
    mkdir -p "$log_dir" 2>/dev/null || true
fi

ts=$(date '+%Y-%m-%dT%H:%M:%S%z')
original=$(printf '%s' "${SSH_ORIGINAL_COMMAND:-}" | tr '\n' ' ')

printf '%s\tconn=%s\toriginal=%s\texec=%s\n' \
    "$ts" "${SSH_CONNECTION:-}" "$original" "$*" >> "$LOG_FILE" 2>/dev/null || true

exec "$@"
