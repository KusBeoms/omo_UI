# OmO Desktop

Figma의 OmO 데스크톱 프로토타입을 기반으로 만든 SwiftUI macOS 앱입니다. 설치된 `omo`, `pi`, `opencode`, `codex`, `claude` 중 하나를 로컬 프로세스로 실행합니다.

## 실행

```bash
./Support/build-app.sh
open dist/OmO.app
```

macOS 14 이상과 Swift 5.10 이상이 필요합니다. 빌드된 `dist/OmO.app`은 Finder에서 열거나 응용 프로그램 폴더로 옮길 수 있습니다. 로컬에서 실행할 수 있도록 애드혹 서명합니다.

- 앱은 `~/.local/bin/omo`, Homebrew 경로, `PATH` 순으로 omo를 찾습니다. **설정 → 모델 연결**에서도 실행 파일 경로를 지정할 수 있습니다.
- 입력창 아래의 하네스 버튼이나 **설정 → 모델 연결**에서 하네스를 고릅니다. pi는 권한 설정이 없어 도구를 확인 없이 실행합니다. codex는 터미널에서 `codex login`을 먼저 해야 합니다.
- 모델과 인증은 설치된 omo 설정을 사용합니다. 사용할 모델이 없다면 기존 omo에서 모델 제공자 인증을 완료한 뒤 **연결**을 누르세요.
- **프로젝트 또는 폴더**에서 작업 폴더를 고릅니다. 선택 전에는 앱 지원 폴더 안의 전용 작업 공간을 사용합니다. 파일 첨부는 이미지 또는 UTF-8 텍스트를 지원합니다.
- 사이드바에서 Chat / Code를 전환하고, Code의 우측 패널에서 Git 변경 사항, 작업 폴더, 터미널 출력과 도구 실행 로그를 확인할 수 있습니다. 터미널 패널의 `git status` 버튼은 선택한 폴더에서 실제 명령을 실행합니다.
- 대화는 `~/Library/Application Support/OmO Desktop/Sessions`의 omo 세션 파일에 자동 저장됩니다. 사이드바에서 이전 대화를 다시 열고 이어갈 수 있습니다.
- **⌘B** 사이드바 열기/닫기, **⌘=** / **⌘-** 전체 UI 확대/축소(80~140%, 다음 실행에도 유지), **⌘0** 원본 크기.
- **⌘K** 검색, **⌘R** 대화 이름 바꾸기, **⌘O** 폴더 선택, **⌘,** 모델 연결 설정. 입력 중 **Return**으로 전송하고 **Shift+Return**으로 줄을 바꿉니다.

테스트는 `./Support/test.sh`로 실행합니다. [docs/testing.md](docs/testing.md)를 참고하세요.

앱 내부의 UI와 어댑터 구조는 [docs/adapter.md](docs/adapter.md)에 있습니다.

엔진 계약은 [Senpi RPC 문서](https://github.com/code-yeongyu/senpi/blob/main/packages/coding-agent/docs/rpc.md)를 따릅니다. 로컬 확인에 사용한 엔진은 omo 5.1.92입니다.
