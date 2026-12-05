# 테스트

```bash
./Support/test.sh
```

Swift Testing을 씁니다. Command Line Tools에는 XCTest가 없습니다.

| 타깃 | 대상 |
|------|------|
| AdapterTests | JSON 해석, omo와 pi의 실행 옵션과 요청 |
| AppTests | `Workspace`의 엔진 전환, 대화 저장, 전송, 첨부 |

- AdapterTests는 임시 폴더에 만든 python3 가짜 엔진을 실행합니다.
- AppTests는 가짜 `AgentAdapter`를 씁니다.
- 설치된 omo, pi와 모델 호출은 필요 없습니다.
- `Workspace(storage:)`에 폴더를 주면 `UserDefaults`에 설정을 쓰지 않습니다.
- 화면 모양은 테스트하지 않습니다.

## Command Line Tools 빌드

CLT의 27.2 SDK에는 `SwiftUIMacros`가 없습니다. `build-app.sh`와 `test.sh`는
`Support/sdk.sh`로 26.5 SDK를 고릅니다. `swift build`를 직접 실행할 때는
`SDKROOT`를 지정해야 합니다.

```bash
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk swift build
```
