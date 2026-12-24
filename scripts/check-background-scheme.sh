#!/bin/bash
set -euo pipefail
scheme="$1"
check='count(/Scheme/TestAction[@shouldUseLaunchSchemeArgsEnv="NO"]) = 1
    and count(/Scheme/TestAction/CommandLineArguments/CommandLineArgument[@isEnabled="YES" and @argument="-TodoUnitTestHost"]) = 1
    and count(/Scheme/TestAction/Testables/TestableReference) = 1
    and /Scheme/TestAction/Testables/TestableReference/BuildableReference/@BlueprintName = "todo blockTests"'
if [[ "$(xmllint --xpath "$check" "$scheme")" != true ]]; then
    echo "后台测试方案缺少隔离参数或包含额外测试目标。" >&2
    exit 1
fi
