#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

team="${TODO_DEV_TEAM:-4727XHULQX}"
xcodebuild build -project "todo block.xcodeproj" -scheme "todo block" \
    -configuration Debug -destination 'platform=macOS' SYMROOT="$PWD/build" \
    CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" \
    PROVISIONING_PROFILE_SPECIFIER= DEVELOPMENT_TEAM="$team"
./scripts/verify-signature.sh "build/Debug/todo block.app" "$team"
