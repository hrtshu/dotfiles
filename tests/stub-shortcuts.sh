#!/bin/sh
# stub-shortcuts.sh — テスト用の `shortcuts` コマンドのスタブ
#
# テストハーネスが `shortcuts` という名前で PATH 先頭に置く。
# 振る舞い:
#   list            「タスク新規作成」と「テスト失敗」の2件を返す
#   run <名前>      標準入力を $STUB_CAPTURE (未設定なら /dev/null) へ保存し、
#                   「テスト失敗」なら stderr へ書いて終了コード3で失敗、
#                   それ以外は "stub-output:<名前>" を標準出力へ返して成功する

set -u

case "${1:-}" in
  list)
    printf '%s\n' 'タスク新規作成' 'テスト失敗'
    ;;
  run)
    name="${2:-}"
    cat > "${STUB_CAPTURE:-/dev/null}"
    if [ "$name" = 'テスト失敗' ]; then
      echo "stub failure detail" >&2
      exit 3
    fi
    printf 'stub-output:%s' "$name"
    ;;
  *)
    echo "stub: unknown subcommand: ${1:-}" >&2
    exit 64
    ;;
esac
