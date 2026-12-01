# 쓱싹 (Sseuksak)

macOS용 작은 청소 앱. 캐시 · 로그 · 휴지통 같은 정크를 찾아 지우고, 큰 파일을 찾고, 앱을 관련 파일과 함께 제거한다(한국어 화면).

SwiftUI 네이티브 앱이다. 네트워크 통신 · 분석 · 자동 업데이트 · 텔레메트리가 없고, sudo · 관리자 권한을 쓰지 않는다.

> **초기 버전이다.** 파일을 지우는 도구이므로 사용자 책임으로 쓴다. 정리 전에 무엇을 지우는지 확인 창을 꼭 읽고, 중요한 자료는 백업해 둔다. MIT 라이선스로 배포하며 어떤 보증도 하지 않는다.

## 설치

```sh
curl -fsSL https://raw.githubusercontent.com/chonghg22/sseuksak/main/install.sh | bash
```

- GitHub 최신 릴리스의 `Sseuksak.zip`을 받아 sha256을 확인한 뒤 `/Applications/쓱싹.app`에 설치한다. `/Applications`에 쓸 수 없으면 `~/Applications`에 설치한다. sudo는 쓰지 않는다.
- 이미 설치돼 있으면 새 버전으로 바꾼다(업데이트도 같은 명령). 쓱싹이 실행 중이면 종료하라고 알리고 멈춘다.
- 설치 위치를 바꾸려면 `SSEUKSAK_INSTALL_DIR=~/Apps`처럼 환경변수를 준다.
- macOS 14 이상, Apple Silicon · Intel 모두(범용 앱).

**공증받지 않은 앱이다.** ad-hoc 서명만 했기 때문에 릴리스 페이지에서 zip을 브라우저로 받아 열면 macOS(Gatekeeper)가 "확인되지 않은 개발자" 등으로 막는다. 그래서 위 설치 스크립트를 권한다(curl로 받은 파일은 격리 표시가 붙지 않는다). 브라우저로 받았다면 Finder에서 앱을 우클릭 › 열기로 한 번 허용하거나, 시스템 설정 › 개인정보 보호 및 보안에서 "그래도 열기"를 누른다.

스크립트를 먼저 읽어 보고 싶으면: [install.sh](install.sh)

## 제거

```sh
curl -fsSL https://raw.githubusercontent.com/chonghg22/sseuksak/main/install.sh | bash -s -- --uninstall
```

`/Applications`와 `~/Applications`의 쓱싹(번들 ID `io.github.sseuksak`인 것만)을 지운다. Finder에서 앱을 휴지통으로 옮겨도 된다. 설정 파일 `~/Library/Preferences/io.github.sseuksak.plist`가 남을 수 있다.

## 기능

### 스마트 스캔(첫 화면)

버튼 하나로 아래 분류를 모두 스캔해 분류별 용량과 항목을 보여 준다. 체크한 것만 정리한다. 디스크 전체 · 사용 · 여유 용량도 보여 준다. 스캔은 백그라운드에서 돌고 진행 상황이 보이며 취소할 수 있다.

| 분류 | 위치 | 등급 |
| --- | --- | --- |
| 사용자 캐시 | `~/Library/Caches`의 앱별 폴더 | 안전 |
| 브라우저 캐시 | Chrome · Edge · Firefox · Safari의 캐시 폴더만 | 안전 |
| 개발 도구 캐시 | `~/.npm/_cacache`, Homebrew · pip · pnpm · ms-playwright 캐시, `~/.gradle/caches`, `~/.cache`의 도구별 폴더 | 주의 |
| | Xcode DerivedData, CoreSimulator 캐시 | 안전 |
| 앱 업데이트 잔여물 | Caches 안의 `*-updater`, `*.ShipIt` | 안전 |
| 로그 | `~/Library/Logs` | 안전 |
| 휴지통 | `~/.Trash` | 주의 |
| Docker 데이터 | `~/Library/Containers/com.docker.docker/Data` | 안내만 |

- **안전**: 지워도 저절로 다시 만들어진다. 기본으로 체크한다.
- **주의**: 지우면 다시 내려받아야 하거나 되돌릴 수 없다. 기본으로 해제하고, 무엇을 잃는지 한 줄로 보여 준다.
- **안내만**: 용량만 보여 준다. Docker 데이터는 쓱싹이 지우지 않는다 — Docker Desktop의 정리 기능이나 `docker system prune`을 쓴다.

브라우저는 캐시 폴더만 다룬다. 방문 기록 · 쿠키 · 로그인 정보 · 프로필 데이터는 건드리지 않는다. 캐시 폴더는 폴더 자체를 남기고 그 안의 내용만 지운다.

### 큰 파일 찾기

홈 폴더(또는 그 안에서 고른 폴더)에서 기준 크기(기본 100MB, 50MB~5GB) 이상인 파일을 찾는다. 크기 · 수정일 · 위치를 보여 주고 열마다 정렬할 수 있다. 더블클릭이나 "Finder에서 보기"로 위치를 열고, 고른 파일을 휴지통으로 옮긴다.

다음은 보지 않는다: `~/Library`, 숨김 폴더 · 파일, 음악 · TV 앱 보관함, 패키지(.app, 사진 보관함 등) 안.

### 앱 제거

`/Applications`와 `~/Applications`의 앱 목록(아이콘 · 크기)을 보여 준다. `/System`의 기본 앱(과 그곳을 가리키는 링크)은 빠진다. 앱을 고르면 번들 ID로 `~/Library` 아래의 관련 파일을 찾아 보여 준다.

찾는 곳: Application Support, Caches, Preferences(ByHost 포함), Containers, Group Containers, Saved Application State, Logs, LaunchAgents, HTTPStorages, WebKit, Cookies, Application Scripts.

- 번들 ID가 **정확히** 맞는 이름만 잡는다. `com.example.app`을 찾을 때 `com.example.app.helper`나 `com.example.application`은 잡지 않는다.
- 폴더 이름이 앱 이름과 똑같은 Application Support · Logs 폴더는 "이름 일치"로 보여 주되 기본으로 고르지 않는다.
- 실행 중인 앱은 먼저 종료하라고 알리고, 종료할 때까지 제거 버튼을 막는다.
- 앱과 관련 파일은 모두 휴지통으로 옮긴다(되돌릴 수 있다).

## 안전 규칙

이 앱은 파일을 지운다. 그래서 아래 규칙을 코드로 강제하고 시험한다.

1. **지우는 코드는 한 곳뿐이다.** `Sources/SseuksakCore/Cleaner.swift`의 `Cleaner`만 파일을 지우거나 옮긴다.
2. **임의 경로를 받지 않는다.** `Cleaner`의 입구는 "스캔 결과 + 항목 ID"만 받는다. 고른 ID에 해당하는 경로를 스캔 결과에서 꺼내 쓰고, 정리하는 순간 경로마다 다시 검사한다.
3. **경로마다 검사한다**(`PathGuard`). 부모 폴더의 심볼릭 링크를 모두 풀어 표준화한 경로가 허용 루트 **안**에 있어야 한다.
   - 허용 루트 자체, 홈 폴더, `/`, `/System`, `/Library`, `/Applications`, `/Users`와 홈의 주요 폴더(문서 · 데스크탑 · `~/Library` 등) 자체는 거부한다. 대소문자만 다른 이름도 거부한다.
   - `/System`, `/usr`, `/bin`, `/sbin` 아래는 무조건 거부한다.
   - `..` 성분이 든 경로, 없는 경로는 거부한다.
   - **허용 루트가 심볼릭 링크이거나 링크를 거치면 그 루트를 쓰지 않는다.** 예를 들어 `~/.cache`가 `~/Documents/Projects`를 가리키는 링크이면 그 안을 캐시로 보여 주지도, 지우지도 않는다. 허용 루트는 정리할 때마다 디스크에서 다시 확인한다.
   - 심볼릭 링크는 따라가지 않고 링크만 지운다. 휴지통 이동에서는 링크를 옮기지 않고 건너뛴다.
4. **다른 볼륨으로 넘어가지 않는다.** 지울 폴더 자체나 그 안 어딘가에 다른 볼륨(디스크 이미지 · 네트워크 드라이브)이 붙어 있으면 그 항목을 통째로 건너뛴다.
5. **지우는 방식이 나뉜다.**
   - 캐시 · 로그 · 휴지통 비우기: 바로 삭제(공간 확보가 목적). 허용 루트는 캐시 · 로그 · 휴지통 폴더들뿐이다.
   - 큰 파일 · 앱 · 앱 관련 파일: 반드시 휴지통으로 이동(`FileManager.trashItem`). 허용 루트는 홈 폴더와 앱 폴더다.
6. **정리 전에는 항상 확인 창을 띄운다**(무엇을, 얼마나). 휴지통 비우기도 마찬가지다.
7. **실패한 항목은 건너뛰고** 결과에 "건너뜀 n개"로 보여 준다(사유 포함).
8. **권한이 없어 못 읽는 폴더는 조용히 건너뛰고**, 전체 디스크 접근 권한 설정을 여는 버튼을 보여 준다.

시험(`swift test`)은 모두 임시 폴더의 가짜 홈에서 돈다. 실제와 비슷한 홈을 만들어 스캔 → 전부 선택 → 정리 · 휴지통 이동 · 앱 제거를 끝까지 돌리고, 바깥에 둔 표식 파일이 그대로인지 확인한다. 홈이 심볼릭 링크인 경우, 홈 이름에 공백과 조합형 한글이 든 경우, 외장 볼륨 · 대소문자 구분 볼륨(디스크 이미지를 붙여서)에 홈이 있는 경우, 캐시 폴더 안에 볼륨이 붙은 경우, 하드 링크, 스캔과 정리 사이에 폴더가 링크로 바뀐 경우를 시험한다.

### 알려진 한계

- 검사와 실제 삭제 사이의 아주 짧은 틈에 같은 사용자 권한의 다른 프로그램이 경로를 링크로 바꾸는 경우까지는 막지 못한다.
- 큰 파일 · 앱 관련 파일은 스캔 뒤 같은 경로에 다른 파일이 생기면 그 파일을 휴지통으로 옮긴다(휴지통에서 되돌릴 수 있다).
- 하드 링크가 걸린 파일은 지워도 다른 이름이 남아 있으면 공간이 생기지 않는다(확보 용량이 실제보다 크게 보일 수 있다).

## 권한

- **전체 디스크 접근 권한**(선택): 휴지통 · Safari 캐시처럼 보호된 폴더를 읽으려면 필요하다. 시스템 설정 › 개인정보 보호 및 보안 › 전체 디스크 접근 권한에서 쓱싹을 켠다. ad-hoc 서명이라 앱을 새 버전으로 바꾸면 권한을 다시 줘야 할 수 있다.
- **데스크탑 · 문서 · 다운로드**: 큰 파일 찾기를 처음 돌리면 macOS가 접근을 허용할지 묻는다. 답할 때까지 스캔이 그 폴더에서 기다린다.
- App Sandbox는 쓰지 않는다(`~/Library`를 읽어야 하기 때문).

## 직접 빌드

요구 사항: macOS 14 이상, Swift 5.10 이상(Xcode 또는 Command Line Tools: `xcode-select --install`). Xcode 없이 된다.

```sh
git clone https://github.com/chonghg22/sseuksak.git
cd sseuksak
scripts/build-app.sh               # 이 맥의 아키텍처로 → dist/쓱싹.app (아이콘 · Info.plist · ad-hoc 서명)
scripts/build-app.sh --universal   # arm64 + x86_64 범용
open dist/쓱싹.app
swift test                         # Core 시험(임시 폴더에서만)
```

버전은 `VERSION` 파일 하나에서 정한다. 릴리스는 `scripts/release.sh <버전>`으로 범용 앱 → zip → sha256을 만들고, `--upload`를 붙이면 태그 `v<버전>`의 GitHub 릴리스를 만든다.

### 읽기 전용 스캔 명령

```sh
swift run sseuksak-scan junk            # 정크 분류별 용량
swift run sseuksak-scan large --min-mb 100
swift run sseuksak-scan apps
swift run sseuksak-scan related /Applications/어떤앱.app
swift run sseuksak-scan junk --json     # 결과를 JSON으로
```

아무것도 지우거나 옮기지 않는다.

## 구성

```
Sources/SseuksakCore   스캔 · 삭제 로직(Foundation만, UI 없음). 결과 타입은 모두 Codable
Sources/Sseuksak       SwiftUI 앱
Sources/sseuksak-scan  읽기 전용 스캔 명령
Tests/SseuksakCoreTests  Core 시험(Swift Testing)
scripts/build-app.sh   앱 번들 만들기(--universal: arm64 + x86_64)
scripts/release.sh     릴리스 zip · sha256 만들기(--upload: GitHub 릴리스)
install.sh             한 줄 설치 · 제거 스크립트
scripts/make-icon.swift  앱 아이콘 그리기
```

## 다음에 할 것

- Homebrew tap(`brew install --cask`)
- 공증(Developer ID 서명)
- 디스크 사용량 지도
- 메뉴 막대 상태 표시
- 로그인 항목 관리
- 악성코드 검사
- 같은 Core를 쓰는 MCP 서버(명령줄 실행 파일)

## English

Sseuksak ("swish") is a small native macOS cleaner with a Korean UI: it finds and removes caches, logs and Trash contents, finds large files, and uninstalls apps together with their exactly-matching support files. No network access, no telemetry, no sudo.

- Install: `curl -fsSL https://raw.githubusercontent.com/chonghg22/sseuksak/main/install.sh | bash` (installs to `/Applications`, or `~/Applications` if not writable; set `SSEUKSAK_INSTALL_DIR` to override). Uninstall: append `-s -- --uninstall`.
- macOS 14+, universal binary (Apple Silicon and Intel). The app is ad-hoc signed and **not notarized**, so a zip downloaded through a browser will be blocked by Gatekeeper; the install script avoids that.
- **Early version. It deletes files — use at your own risk.** Junk is deleted only inside cache/log/Trash folders; user files and apps are only moved to the Trash. Every path is re-checked before removal (no symlinked roots, no crossing into other volumes, protected folders refused).
- Build from source with just the Command Line Tools: `scripts/build-app.sh`, tests with `swift test`.
- License: MIT.
