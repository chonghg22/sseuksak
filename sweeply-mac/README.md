# sweeply-mac

맥 앱과 맥 전용 부품.

- `Sources/Sweeply`: SwiftUI 앱(스마트 스캔 · 큰 파일 찾기 · 앱 제거 · AI 연결 화면). 한국어 화면.
- `Sources/SweeplyConnect`: AI 앱(Claude Desktop · Claude Code · Cursor) 설정에 MCP 서버를 넣고 빼는 일. 설정 파일 병합(백업 · 우리 항목만), `claude mcp add/remove`, 예전 이름(`sseuksak`) 항목을 새 이름으로 옮기기.
- `Tests/SweeplyConnectTests`: 연결 · 해제 · 이름 옮기기 시험(가짜 홈 · 가짜 claude).
- `Sources/SweeplyUpdate`: 새 버전 알림(기본 꺼짐). 켜면 GitHub Releases latest를 익명 GET 하루 최대 한 번, x.y.z 비교. 내려받기 · 설치 없음.
- `Tests/SweeplyUpdateTests`: 버전 비교 · 하루 제한 · 실패 처리 · 꺼짐 시험(가짜 릴리스 원천, 네트워크 없이).
- `make-icon.swift`: 앱 아이콘을 그린다(`scripts/build-app.sh`가 부른다).

앱 번들은 루트에서 `scripts/build-app.sh`로 만든다(`dist/Sweeply.app`, 안에 `sweeply-cli`의 MCP 서버 `sweeply-mcp`가 함께 들어간다).
