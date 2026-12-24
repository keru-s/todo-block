#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if (( $# > 1 )); then echo "用法  $0 [commit]" >&2; exit 64; fi
mkdir -p build
run="$(mktemp -d "$PWD/build/selection.XXXXXXXX")"
echo "Benchmark log  $run/test.log"
if [[ $# == 1 ]]; then
    git archive "$1" -- Config "todo block.xcodeproj" "todo block" "todo blockTests/TestStore.swift" | tar -x -C "$run"
else
    mkdir "$run/todo blockTests"
    cp -R Config "todo block.xcodeproj" "todo block" "$run/"
    cp 'todo blockTests/TestStore.swift' "$run/todo blockTests/"
fi
cp scripts/benchmarks/SelectionBenchmarks.swift "$run/todo blockTests/"
bash scripts/check-background-scheme.sh "$run/todo block.xcodeproj/xcshareddata/xcschemes/todo block.xcscheme"
cd "$run"
flags='$(inherited)'
if [[ -f 'todo block/Views/AppKitEditor/TodoEditorProjection.swift' ]]; then
    flags+=' -DHAS_EDITOR_PROJECTION'
fi
xcodebuild test -project 'todo block.xcodeproj' -scheme 'todo block' -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "$run/DerivedData" -parallel-testing-enabled NO \
    '-only-testing:todo blockTests/SelectionBenchmarks' SWIFT_OPTIMIZATION_LEVEL=-O "OTHER_SWIFT_FLAGS=$flags" \
    INFOPLIST_KEY_LSBackgroundOnly=YES CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Automatic \
    'CODE_SIGN_IDENTITY=Apple Development' "DEVELOPMENT_TEAM=${TODO_DEV_TEAM:-4727XHULQX}" \
    PROVISIONING_PROFILE_SPECIFIER= >test.log 2>&1
grep -E '^(FIRST_NS|SELECTION_NS|WRITE_NS)' test.log
[[ $(grep -c '^SELECTION_NS ' test.log) == 27 ]]
