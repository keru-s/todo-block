#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

usage() {
    echo "用法  ./run.sh [--check | --restart | --help]"
    echo "无参数构建并启动日常版。已有实例时仅 --restart 会在构建成功后请求退出。"
    echo "--check 依次运行后台测试、签名 Debug 构建和内存样例构建，不打开窗口。"
}

case "$#:${1-}" in
    1:--help|1:-h) usage; exit 0 ;;
    1:--check)
        ./scripts/test.sh
        TODO_DEBUG_OUTPUT="$PWD/build/Check" ./scripts/build-debug.sh
        exec ./scripts/ui-harness/run.sh --build-only
        ;;
    0:|1:--restart) ;;
    *) usage >&2; exit 64 ;;
esac

running() {
    local status=0
    pgrep -x 'todo block' >/dev/null || status=$?
    if (( status > 1 )); then exit "$status"; fi
    return "$status"
}

require_restart() {
    if [[ "${1:-}" != --restart ]]; then
        echo "日常版正在运行。如需重新启动，请使用 ./run.sh --restart。" >&2
        exit 1
    fi
}

if running; then require_restart "$@"; fi
TODO_DEBUG_OUTPUT="$PWD/build" ./scripts/build-debug.sh
# 构建期间用户也可能启动日常版。
if running; then
    require_restart "$@"
    osascript -e 'tell application id "com.insight.to-do-block" to quit'
    for ((i=0; i<50; i++)); do
        if ! running; then break; fi
        sleep 0.2
    done
    if running; then
        echo "旧实例仍在运行，请确认待办已保存并正常退出。" >&2
        exit 1
    fi
fi
exec open "build/Debug/todo block.app"
