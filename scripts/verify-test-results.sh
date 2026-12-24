#!/bin/bash
set -euo pipefail

# CI 的两个作业各有独立的全新 DerivedData。空套件和跳过用例均不能算全绿。
if [[ $# != 1 || ! -d "$1" ]]; then
    echo "需要本次测试的唯一 xcresult。" >&2
    exit 1
fi
summary=$(xcrun xcresulttool get test-results summary --path "$1")
test_result_field() { plutil -extract "$1" raw -o - - <<<"$summary"; }
total=$(test_result_field totalTestCount)
passed=$(test_result_field passedTests)
skipped=$(test_result_field skippedTests)
echo "测试通过 $passed / ${total}，跳过 $skipped"
[[ "$total" -gt 0 && "$passed" -eq "$total" && "$skipped" -eq 0 && "$(test_result_field result)" == Passed ]]
