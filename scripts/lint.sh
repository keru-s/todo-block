#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

xcrun python3 scripts/test-launch.py

# 使用 Xcode 自带的解析器，不引入应用依赖。
host="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host"
xcrun swift -I "$host" -L "$host" scripts/ArchitectureLint.swift

# 直接检查工程设置，避免降回 Swift 5 时悄悄丢失编译器检查。
project='todo block.xcodeproj/project.pbxproj'
plutil -convert xml1 -o - "$project" | xmllint --xpath '
  count(//dict[key[.="SWIFT_DEFAULT_ACTOR_ISOLATION"]/following-sibling::*[1]="MainActor"
    and key[.="SWIFT_VERSION"]/following-sibling::*[1]="6.0"
    and key[.="PRODUCT_BUNDLE_IDENTIFIER"]/following-sibling::*[1][
      .="com.insight.to-do-block" or .="com.insight.to-do-block$(TODO_HOST_SUFFIX)"]]) = 2
  and count(//dict[key[.="PRODUCT_BUNDLE_IDENTIFIER"]/following-sibling::*[1]="com.insight.to-do-block$(TODO_HOST_SUFFIX)" and ../key[.="name"]/following-sibling::*[1]="Debug"]) = 1
  and not(//key[.="TODO_HOST_SUFFIX"])
  and count(//key[.="MACOSX_DEPLOYMENT_TARGET"]) >= 2
  and not(//key[.="MACOSX_DEPLOYMENT_TARGET"]/following-sibling::*[1][.!="15.7"])
  and not(//dict[key[.="isa"]/following-sibling::*[1]="PBXFileReference"
    and key[.="path"]/following-sibling::*[1][contains(., ".framework") or contains(., ".xcframework")]
    and not(key[.="sourceTree"]/following-sibling::*[1]="SDKROOT")])
  and not(//string[.="XCRemoteSwiftPackageReference" or .="XCLocalSwiftPackageReference"])
' - | grep -qx true || {
    echo '检查应用的 Debug 和 Release 编译设置、部署目标或外部依赖。' >&2
    exit 1
}

if [[ -n "${PR_COMMIT_RANGE:-}" ]]; then
    subjects=$(git log --no-merges --format=%s "$PR_COMMIT_RANGE")
    if grep -qEv '^(feat|fix|refactor|test|docs|chore):[[:space:]]*[^[:space:]]|^$' <<<"$subjects"; then
        echo '提交需要 feat、fix、refactor、test、docs 或 chore 前缀，后接冒号和标题。' >&2
        exit 1
    fi
fi
