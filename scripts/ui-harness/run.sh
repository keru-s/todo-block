#!/bin/bash
set -euo pipefail

usage() {
    echo "用法  ./scripts/ui-harness/run.sh [--build-only]"
    echo "构建独立签名的内存样例。默认打开窗口，--build-only 只构建并输出应用路径。"
}

if [[ $# -gt 1 ]]; then usage >&2; exit 2; fi
case "${1:-}" in
    --help|-h) usage; exit 0 ;;
    --build-only|"") ;;
    *) usage >&2; exit 2 ;;
esac

if pgrep -x TodoUIHarness >/dev/null; then
    echo "请先退出已打开的 TodoUIHarness，再构建新样例。" >&2
    exit 1
fi

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
output="$root/build/UIHarness"
mkdir -p "$output"
stage="$(mktemp -d "$output/project.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT

project="todo block.xcodeproj"
scheme="xcshareddata/xcschemes"
mkdir -p "$stage/$project/$scheme" "$stage/todo block"
cp "$root/$project/project.pbxproj" "$stage/$project/"
cp "$root/$project/$scheme/todo block.xcscheme" "$stage/$project/$scheme/"
cp -R "$root/Config" "$stage/"
cp -R "$root/todo block/"{Views,Models,Services,Assets.xcassets,AppIcon.icon} "$stage/todo block/"
cp "$here/HarnessApp.swift" "$here/Samples.swift" "$root/todo blockTests/ImportPreviewSample.swift" "$stage/todo block/"

team="${TODO_DEV_TEAM:-4727XHULQX}"
bundle_id="com.insight.todo-block.ui-harness"
if ! xcodebuild build -project "$stage/$project" -scheme "todo block" \
    -configuration Debug -destination 'platform=macOS' -derivedDataPath "$output/DerivedData" \
    CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Automatic "CODE_SIGN_IDENTITY=Apple Development" \
    PROVISIONING_PROFILE_SPECIFIER= "DEVELOPMENT_TEAM=$team" "SYMROOT=$output/Products" \
    "PRODUCT_BUNDLE_IDENTIFIER=$bundle_id" PRODUCT_NAME=TodoUIHarness PRODUCT_MODULE_NAME=TodoUIHarness \
    > "$output/build.log" 2>&1; then
    tail -40 "$output/build.log" >&2
    echo "完整日志  $output/build.log" >&2
    exit 1
fi

app="$output/Products/Debug/TodoUIHarness.app"
codesign --verify --deep --strict "$app"
signature="$(codesign -dv "$app" 2>&1)"
grep -Fxq "Identifier=$bundle_id" <<<"$signature"
grep -Fxq "TeamIdentifier=$team" <<<"$signature"
echo "$app"
if [[ "${1:-}" != --build-only ]]; then
    open "$app"
fi
