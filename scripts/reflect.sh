#!/usr/bin/env bash
# Reflection session with a persistent, comparable record.
#   ./scripts/reflect.sh [--date YYYY-MM-DD]
# Starts aichat with the `reflection` role and a named session
# (reflect-YYYY-MM-DD), then copies the session to reflections/.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

date_str="$(date +%F)"
while [ $# -gt 0 ]; do
    case "$1" in
        --date)
            [ $# -ge 2 ] || die "--date needs a value (YYYY-MM-DD)"
            date_str="$2"; shift 2 ;;
        -h|--help)
            echo "Usage: scripts/reflect.sh [--date YYYY-MM-DD]"
            exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
done

rec_dir="$ROOT/reflections"
mkdir -p "$rec_dir"
session="reflect-$date_str"

prev="$(ls -1 "$rec_dir"/reflect-*.yaml 2>/dev/null | grep -v "/$session.yaml$" | sort | tail -n 1 || true)"
if [ -n "$prev" ]; then
    printf '\n 上一次记录: %s\n 进 aichat 后先输入:  .file %s\n\n' "$prev" "$prev"
else
    printf '\n 还没有上一次记录（第一次 reflection）。\n\n'
fi

export AICHAT_SAVE_SESSION=true
rc=0
"$SCRIPT_DIR/start.sh" -r reflection -s "$session" || rc=$?

src="$ROOT/state/aichat/sessions/$session.yaml"
if [ -f "$src" ]; then
    cp "$src" "$rec_dir/$session.yaml"
    printf '\n 记录已保存: %s\n' "$rec_dir/$session.yaml"
else
    printf '\n 没找到本次会话文件（可能一开始就退出了）。\n' >&2
fi
exit "$rc"
