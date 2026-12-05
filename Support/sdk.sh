# source 전용
tools=/Library/Developer/CommandLineTools
test_args=()
# CLT의 27.2 SDK에는 SwiftUIMacros 없음
if [[ "$(xcode-select -p)" == "$tools" && ! -e "$tools/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" \
      && -d "$tools/SDKs/MacOSX26.5.sdk" ]]; then
    export SDKROOT="${SDKROOT:-$tools/SDKs/MacOSX26.5.sdk}"
    # 26.5 SDK에서는 테스트 매크로 경로 지정 필요
    test_args=(-Xswiftc -plugin-path -Xswiftc "$tools/usr/lib/swift/host/plugins/testing")
fi
