# sweeply-mac

맥 앱과 맥 전용 부품.

- `Sources/Sweeply`: SwiftUI 앱(스마트 스캔 · 큰 파일 찾기 · 앱 제거 · AI 연결 화면). 한국어 화면.
- `Sources/SweeplyConnect`: AI 앱(Claude Desktop · Claude Code · Cursor) 설정에 MCP 서버를 넣고 빼는 일. 설정 파일 병합(백업 · 우리 항목만), `claude mcp add/remove`, 예전 이름(`sseuksak`) 항목을 새 이름으로 옮기기.
- `Tests/SweeplyConnectTests`: 연결 · 해제 · 이름 옮기기 시험(가짜 홈 · 가짜 claude).
- `make-icon.swift`: 앱 아이콘을 그린다(`scripts/build-app.sh`가 부른다).

앱 번들은 루트에서 `scripts/build-app.sh`로 만든다(`dist/Sweeply.app`, 안에 `sweeply-cli`의 MCP 서버 `sweeply-mcp`가 함께 들어간다).
