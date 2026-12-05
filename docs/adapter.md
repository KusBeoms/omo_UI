# 엔진 어댑터

## 타깃

| 타깃 | 역할 | 의존 |
|------|------|------|
| AgentKit | 모델, 이벤트, 프로토콜, 로컬 명령 | 없음 |
| OmoAdapter | omo 실행, JSONL 통신, JSON 해석 | AgentKit |
| OmODesktop | SwiftUI 화면과 앱 상태 | 둘 다 |

OmODesktop에서 `OmoAdapter`를 가져오는 곳은 `App.swift` 하나입니다.
화면과 `Workspace`는 `AgentKit` 타입만 씁니다.

## 계약

- `AgentAdapter`: 실행 파일 찾기, 권한 목록, 세션 생성
- `AgentSession`: 대화 하나에 대응하는 엔진 연결
- `AgentEvent`: 엔진이 보내는 알림. 모르는 알림은 어댑터에서 버립니다.

## 다른 엔진 추가

`AgentAdapter`와 `AgentSession`을 구현한 타깃을 만들고 `App.swift`에서
`Workspace(adapter:)`에 넘깁니다.

아직 omo에 맞춰져 있어 함께 바꿔야 하는 부분:

- 화면의 안내 문구에 있는 omo 이름
- 설정 키 `omoExecutable`과 세션 파일 확장자 `.jsonl`
