#!/bin/bash
set -euo pipefail

usage() {
    echo '用法  ./scripts/run-ui-tests.sh --dedicated-desktop [测试类[/测试方法] ...]'
    echo '只在独立 macOS 桌面运行。界面测试会控制鼠标、键盘和剪贴板。'
    echo '在日常桌面使用 ./scripts/test.sh。'
}
case "${1:-}" in
    --help|-h) usage; exit 0 ;;
    --dedicated-desktop) shift ;;
    *) usage >&2; exit 64 ;;
esac

cd "$(dirname "$0")/.."
if pgrep -x 'todo block' >/dev/null; then
    echo '检测到运行中的待办实例，未启动界面测试。' >&2
    exit 1
fi

selectors=()
for selection in "$@"; do
    selectors+=("-only-testing:todo blockUITests/$selection")
done
if [[ $# -eq 0 ]]; then selectors=("-only-testing:todo blockUITests"); fi
signing=(CODE_SIGN_STYLE=Automatic "CODE_SIGN_IDENTITY=Apple Development" "DEVELOPMENT_TEAM=${TODO_DEV_TEAM:-4727XHULQX}")
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)
fi

exec xcodebuild test TODO_HOST_SUFFIX=.desktop-tests -project "todo block.xcodeproj" -scheme "Desktop UI" \
    -configuration Debug -destination 'platform=macOS' -parallel-testing-enabled NO \
    -derivedDataPath build/SignedDerivedData "${selectors[@]}" \
    CODE_SIGNING_ALLOWED=YES "${signing[@]}" PROVISIONING_PROFILE_SPECIFIER=
