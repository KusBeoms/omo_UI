# 엔진 어댑터

## 타깃

| 타깃 | 역할 | 의존 |
|------|------|------|
| AgentKit | 모델, 이벤트, 프로토콜, 로컬 명령 | 없음 |
| JSONLAgent | JSONL 통신, JSON 해석, 실행 파일 찾기 | AgentKit |
| OmoAdapter | omo 실행 옵션과 omo 전용 요청 | AgentKit, JSONLAgent |
| PiAdapter | pi 실행 옵션과 pi 전용 요청 | AgentKit, JSONLAgent |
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
새 대화에만 적용되고, 대화 중에 바꾸면 입력을 유지한 채 새 대화가 열립니다. 대화는 만든
엔진으로 다시 열립니다. 엔진 기록이 없는 예전 대화는 omo로 엽니다.

실행 파일 경로는 `<엔진 id>Executable` 설정에 엔진마다 저장합니다.

## omo와 pi의 차이

| 항목 | omo | pi |
|------|-----|----|
| 권한 설정 | 있음 | 없음, 도구를 확인 없이 실행 |
| 추론 수준 | 모델 정보에 포함 | `get_available_thinking_levels` |
| 확인창 응답 | `uiRequestId`, 응답 있음 | `id`, 응답 없음 |
| 중단 | `abort`가 `idle` 반환 | `clear_queue` 후 `abort` |
| 설치 위치 | 공통 경로 | 공통 경로와 nvm |

## 다른 엔진 추가

`AgentAdapter`와 `AgentSession`을 구현한 타깃을 만들고 `App.swift`의
`Workspace(adapters:)`에 넣습니다. JSONL 방식이면 `JSONLSession`을 쓸 수
있습니다.
