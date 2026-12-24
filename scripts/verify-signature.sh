#!/bin/bash
set -euo pipefail

app="${1:?请指定待检查的应用路径}"
codesign --verify --deep --strict "$app"
signature="$(codesign -dv "$app" 2>&1)"
grep -Fxq "Identifier=com.insight.to-do-block" <<<"$signature"
if [[ -n "${2:-}" ]]; then
    grep -Fxq "TeamIdentifier=$2" <<<"$signature"
fi

plist="$(mktemp)"
trap 'rm -f "$plist"' EXIT
codesign -d --entitlements - --xml "$app" > "$plist"
for key in com.apple.security.app-sandbox com.apple.security.files.user-selected.read-write; do
    if [[ "$(xmllint --xpath "count(/plist/dict/key[.='$key']/following-sibling::*[1][self::true])" "$plist")" != 1 ]]; then
        echo "$app 缺少签名权限 $key" >&2
        exit 1
    fi
done
