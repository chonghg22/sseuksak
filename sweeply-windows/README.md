# sweeply-windows

**예정.** Windows 버전이 들어올 자리다. 아직 코드가 없다.

지금 엔진(`sweeply-core`)은 macOS 전용이라 그대로 가져다 쓸 수 없다. 함께 지킬 것은 MCP 도구 규약과 안전 규칙이다(`sweeply-core/README.md` 참고).

규약 중 JSON으로 뽑아 둔 것(도구 스키마 · 등급 · 분류 문구 · 시간 한도)은 [`shared/contract/`](../shared/contract/README.md)에 있다. Windows 시험도 이 파일과 비교한다.
