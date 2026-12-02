# sweeply-core

검사 · 삭제 엔진(`SweeplyCore`)과 그 시험. 맥 앱(`sweeply-mac`)과 명령줄 도구(`sweeply-cli`)가 함께 쓴다.

- 정크 검사(캐시 · 로그 · 휴지통 · 개발 도구 캐시), 큰 파일 찾기, 앱과 딸린 파일 찾기, 디스크 용량.
- 지우는 코드는 `Cleaner` 한 곳뿐이고, 경로마다 `PathGuard`로 다시 검사한다(저장소 README의 "안전 규칙").
- 제품 이름 상수(`AppIdentity`, `JunkScanner.swift` 끝)도 여기에 있다. 앱 · MCP 서버 · AI 연결이 여기서 읽는다.
- 시험: 루트에서 `swift test --filter SweeplyCoreTests`. 모두 임시 폴더의 가짜 홈에서 돈다.

**Windows에서 그대로 쓸 수 없다.** Swift로 쓴 macOS 전용 엔진이다. 경로(`~/Library/Caches` 등), 휴지통 이동(`FileManager.trashItem`), 볼륨 · 심볼릭 링크 검사(`realpath` · `st_dev`), 앱 번들 · 번들 ID, Launchpad · Dock 정리가 macOS에 묶여 있다. Windows 버전과 나눌 수 있는 것은 코드가 아니라 약속이다: MCP 도구 이름 · 인자 · 결과 모양(`sweeply-cli`의 `ToolDefinitions`), 미리보기 → 확인 토큰 → 사람이 누르는 확인 창의 두 단계, "임의 경로를 받지 않는다 · 허용 루트 안만 · 링크를 따라가지 않는다 · 다른 볼륨으로 넘어가지 않는다" 같은 안전 규칙, 등급(안전 · 주의 · 안내만).
