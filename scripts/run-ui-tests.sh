#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    echo '用法  ./scripts/run-ui-tests.sh --build-only | --dedicated-desktop [测试类[/测试方法] ...]'
    echo '仅编译用 --build-only。运行桌面测试会控制鼠标、键盘和剪贴板。'
    echo '日常后台测试用 ./scripts/test.sh。'
}

options=(TODO_HOST_SUFFIX=.desktop-tests -project "todo block.xcodeproj" -scheme "Desktop UI"
         -configuration Debug -destination 'platform=macOS' -parallel-testing-enabled NO)
case "${1:-}" in
    --help|-h) usage; exit 0 ;;
    --build-only)
        [[ $# == 1 ]] || { usage >&2; exit 64; }
        exec xcodebuild build-for-testing "${options[@]}" -derivedDataPath build/DesktopBuild CODE_SIGNING_ALLOWED=NO ;;
    --dedicated-desktop) shift ;;
    *) usage >&2; exit 64 ;;
esac

if [[ "${GITHUB_ACTIONS:-}" == true ]] || pgrep -x 'todo block' >/dev/null; then
    echo 'GitHub Actions 或已有待办实例运行时不能占用桌面。' >&2
    exit 1
fi
selectors=()
for selection in "$@"; do
    selectors+=("-only-testing:todo blockUITests/$selection")
done
if [[ $# == 0 ]]; then selectors=("-only-testing:todo blockUITests"); fi
exec xcodebuild test "${options[@]}" -derivedDataPath build/SignedDerivedData "${selectors[@]}" \
    CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Automatic "CODE_SIGN_IDENTITY=Apple Development" \
    "DEVELOPMENT_TEAM=${TODO_DEV_TEAM:-4727XHULQX}" PROVISIONING_PROFILE_SPECIFIER=
