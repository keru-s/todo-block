#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source_app="${1:?需要 Release 应用}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/fixture.app"
ditto "$source_app" "$app"
plist="$work/entitlements.plist"
for sandbox in absent false true; do
    for access in absent false true; do
        {
            echo '<plist version="1.0"><dict>'
            if [[ $sandbox != absent ]]; then
                echo "<key>com.apple.security.app-sandbox</key><$sandbox/>"
            fi
            if [[ $access != absent ]]; then
                echo "<key>com.apple.security.files.user-selected.read-write</key><$access/>"
            fi
            echo '</dict></plist>'
        } > "$plist"
        codesign --force --identifier com.insight.to-do-block --entitlements "$plist" --sign - "$app" 2>"$work/sign.log" ||
            { cat "$work/sign.log" >&2; exit 1; }
        codesign --verify --deep --strict "$app"
        expected=1
        if [[ $sandbox == true && $access == true ]]; then expected=0; fi
        status=0
        ./scripts/verify-signature.sh "$app" >"$work/verify.log" 2>&1 || status=$?
        if (( status != expected )); then
            echo "签名检查结果错误 sandbox=$sandbox access=$access status=$status" >&2
            cat "$work/verify.log" >&2
            exit 1
        fi
    done
done
echo '已验证沙盒和文件访问权限的 9 种签名组合'
