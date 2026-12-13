#!/bin/bash
set -euo pipefail

if [[ "${1:-}" == --help ]]; then
    echo "用法  ./scripts/run-unit-tests.sh [测试类[/测试方法] ...]"
    echo "使用后台内存宿主串行运行单测。部分剪贴板测试会使用系统剪贴板。"
    exit 0
fi

repo="$(cd "$(dirname "$0")/.." && pwd)"
output="$repo/build/UnitTests"
mkdir -p "$output"
stage="$(mktemp -d "$output/host.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT

project="todo block.xcodeproj"
scheme="$project/xcshareddata/xcschemes/todo block.xcscheme"
mkdir -p "$stage/$(dirname "$scheme")"
for dir in Config "todo block" "todo blockTests" "todo blockUITests"; do
    ln -s "$repo/$dir" "$stage/$dir"
done
cp "$repo/$project/project.pbxproj" "$stage/$project/"
sed '/<\/LaunchAction>/i\
      <CommandLineArguments><CommandLineArgument argument="-UITestInMemoryStore" isEnabled="YES"/></CommandLineArguments>
' "$repo/$scheme" > "$stage/$scheme"

check='count(/Scheme/TestAction[@shouldUseLaunchSchemeArgsEnv="YES"]) = 1
    and count(/Scheme/LaunchAction/CommandLineArguments) = 1
    and count(/Scheme/LaunchAction/CommandLineArguments/CommandLineArgument[@argument="-UITestInMemoryStore" and @isEnabled="YES"]) = 1'
if [[ "$(xmllint --xpath "$check" "$stage/$scheme")" != true ]]; then
    echo "未能确认单测宿主使用内存库，请检查共享 scheme。" >&2
    exit 1
fi

selectors=()
for selection in "$@"; do
    selectors+=("-only-testing:todo blockTests/$selection")
done
if [[ $# -eq 0 ]]; then
    selectors=("-only-testing:todo blockTests")
fi

log="$output/test.log"
echo "完整单测日志  $log"
if ! xcodebuild test -project "$stage/$project" -scheme "todo block" \
    -configuration Debug -destination 'platform=macOS' -parallel-testing-enabled NO \
    -derivedDataPath "$output/DerivedData" "${selectors[@]}" \
    CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Automatic "CODE_SIGN_IDENTITY=Apple Development" \
    PROVISIONING_PROFILE_SPECIFIER= "DEVELOPMENT_TEAM=${TODO_DEV_TEAM:-4727XHULQX}" \
    INFOPLIST_KEY_LSBackgroundOnly=YES > "$log" 2>&1; then
    grep -E 'error:|Test Case .* failed' "$log" | tail -25 >&2 || true
    tail -18 "$log" >&2
    exit 1
fi
tail -20 "$log"
