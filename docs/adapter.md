# 엔진 어댑터

## 타깃

| 타깃 | 역할 | 의존 |
|------|------|------|
| AgentKit | 모델, 이벤트, 프로토콜, 자식 프로세스, 로컬 명령 | 없음 |
| JSONLAgent | omo와 pi의 JSONL 통신, 실행 파일 찾기 | AgentKit |
| *Adapter | 하네스별 실행 옵션, 요청, 응답 해석 | AgentKit, JSONLAgent |
| OmODesktop | SwiftUI 화면과 앱 상태 | 전부 |

OmODesktop에서 어댑터 타깃을 가져오는 곳은 `App.swift` 하나입니다.
화면과 `Workspace`는 `AgentKit` 타입만 씁니다.

## 계약

- `AgentAdapter`: 엔진 정보, 실행 파일 찾기, 세션 생성과 삭제
- `AgentSession`: 대화 하나에 대응하는 엔진 연결
- `AgentEvent`: 엔진이 보내는 알림. 모르는 알림은 어댑터에서 버립니다.
- `SessionRequest`: 저장 폴더와 대화 키. 파일 기반 엔진은 `file`을 쓰고,
  자체 id를 발급하는 엔진은 `AgentSession.reference`로 돌려줍니다. 앱은
  연결 직후 이 값을 대화에 저장해 다음 연결에 넘깁니다.
- `permissionPresets`가 비어 있으면 화면은 권한 메뉴 대신 확인 없이
  실행한다고 표시합니다.

## 엔진 선택

입력창 아래의 하네스 버튼이나 설정의 모델 연결에서 고릅니다. 고른 엔진은
새 대화에만 적용되고, 대화 중에 바꾸면 입력을 유지한 채 새 대화가 열립니다.
대화는 만든 엔진으로 다시 열립니다.
엔진 기록이 없는 예전 대화는 omo로 엽니다.

실행 파일 경로는 `<엔진 id>Executable` 설정에 엔진마다 저장합니다.

## 하네스별 연결

| 하네스 | 연결 방식 | 대화 식별 | 기본 권한 |
|--------|-----------|-----------|-----------|
| omo | `--mode rpc` JSONL | 앱의 세션 파일 | 자동 (묻지 않음) |
| pi | `--mode rpc` JSONL | 앱의 세션 파일 | 권한 기능 없음 |
| opencode | `serve` HTTP와 SSE | `reference` | 확인 후 실행 |
| codex | `app-server` JSON-RPC | `reference` | 확인 후 실행 |
| claude | `-p` stream-json | 대화 키 UUID | 확인 후 실행 |

- opencode 서버는 127.0.0.1에 실행마다 새 암호를 두고 띄웁니다. 권한은 세션
  규칙으로 보내며 사용자 설정의 `deny`는 유지됩니다.
- codex는 `codex login`이 필요합니다.
- claude의 확인 후 실행에서도 사용자 설정에서 미리 허용한 도구는 묻지
  않습니다. 대화 중에 모두 허용을 고를 수 있도록
  `--allow-dangerously-skip-permissions`를 붙여 실행합니다. 시작 권한은
  바뀌지 않습니다.

## 다른 하네스 추가

`AgentAdapter`와 `AgentSession`을 구현한 타깃을 만들고 `App.swift`의
`Workspace(adapters:)`에 넣습니다. 줄 단위 JSON 프로세스는 `LineProcess`를
쓸 수 있습니다.
