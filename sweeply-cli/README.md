# sweeply-cli

명령줄 도구. 엔진은 `sweeply-core`를 쓴다.

- `Sources/SweeplyMCP` · `Sources/sweeply-mcp`: MCP 서버(stdio). AI 앱이 자식 프로세스로 띄운다. 앱 번들 안 `Contents/MacOS/sweeply-mcp`로 들어가고, 설치 스크립트가 `~/.local/bin/sweeply-mcp` 링크를 만든다. 도구 · 안전 모델은 저장소 README의 "AI 연결(MCP)".
- `Sources/sweeply-scan`: 읽기 전용 검사 명령(확인 · 디버그용). 아무것도 지우지 않는다. `swift run sweeply-scan junk|large|apps|related <앱> [--json]`
- `Tests/SweeplyMCPTests`: 프로토콜 · 지우기 도구 시험(가짜 홈 · 가짜 확인자).

MCP 서버만 빌드: 루트에서 `swift build --product sweeply-mcp`
