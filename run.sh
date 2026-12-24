#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if pgrep -x 'todo block' >/dev/null; then
    osascript -e 'tell application id "com.insight.to-do-block" to quit'
    for ((i=0; i<50; i++)); do
        if ! pgrep -x 'todo block' >/dev/null; then break; fi
        sleep 0.2
    done
    if pgrep -x 'todo block' >/dev/null; then
        echo "旧实例仍在运行，请确认待办已保存并正常退出。" >&2
        exit 1
    fi
fi

./scripts/build-debug.sh
open "build/Debug/todo block.app"
