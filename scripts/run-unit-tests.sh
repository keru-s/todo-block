#!/bin/bash
set -euo pipefail

if [[ "${1:-}" == --help ]]; then
    echo "用法  ./scripts/run-unit-tests.sh [测试类[/测试方法] ...]"
    echo "使用后台宿主、内存库和测试专用恢复目录串行运行单测。使用专用剪贴板。"
    exit 0
fi

repo="$(cd "$(dirname "$0")/.." && pwd)"
output="$repo/build/UnitTests"
mkdir -p "$output"
project="todo block.xcodeproj"
bash "$repo/scripts/check-background-scheme.sh" "$repo/$project/xcshareddata/xcschemes/todo block.xcscheme"

selectors=()
for selection in "$@"; do
    selectors+=("-only-testing:todo blockTests/$selection")
done
if [[ $# -eq 0 ]]; then
    selectors=("-only-testing:todo blockTests")
fi

# 本机不收集覆盖率。Xcode 在测试结束后取回运行数据会请求访问应用容器。
coverage=(-enableCodeCoverage NO)
signing=(CODE_SIGN_STYLE=Automatic "CODE_SIGN_IDENTITY=Apple Development" "DEVELOPMENT_TEAM=${TODO_DEV_TEAM:-4727XHULQX}")
# GitHub 托管机没有开发证书，测试宿主使用本机 ad hoc 签名。
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    coverage=(-enableCodeCoverage YES)
    signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)
fi

log="$output/test.log"
echo "完整单测日志  $log"
if ! xcodebuild test "${coverage[@]}" TODO_HOST_SUFFIX=.background-tests -project "$repo/$project" -scheme "todo block" \
    -configuration Debug -destination 'platform=macOS' -parallel-testing-enabled NO \
    -derivedDataPath "$output/DerivedData" "${selectors[@]}" \
    CODE_SIGNING_ALLOWED=YES "${signing[@]}" PROVISIONING_PROFILE_SPECIFIER= \
    INFOPLIST_KEY_LSBackgroundOnly=YES > "$log" 2>&1; then
    grep -E 'error:|Test Case .* failed' "$log" | tail -25 >&2 || true
    tail -18 "$log" >&2
    exit 1
fi
tail -20 "$log"
