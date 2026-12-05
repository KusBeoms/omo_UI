#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
tools=/Library/Developer/CommandLineTools
sdk="$tools/SDKs/MacOSX26.5.sdk"
args=()
# CLT의 27.2 SDK에는 SwiftUIMacros 없음, 26.5에서는 테스트 매크로 경로 필요
if [[ "$(xcode-select -p)" == "$tools" && -d "$sdk" ]]; then
    export SDKROOT="${SDKROOT:-$sdk}"
    args=(-Xswiftc -plugin-path -Xswiftc "$tools/usr/lib/swift/host/plugins/testing")
fi
swift test ${args[@]+"${args[@]}"} "$@"
