# sweeply-windows

Sweeply의 Windows 버전. 엔진 + 읽기 전용 CLI + **MCP 도우미(`sweeply-mcp.exe`) + AI 요청 확인 창 + AI 연결** + 안전 시험 + CI. 앱 본체(WPF)는 따로 들어온다.

- 스택: C# / .NET 10(LTS). 화면은 나중에 WPF, MCP 도우미는 NativeAOT 콘솔로 붙인다.
- 설계 근거: 계획 보고서 "Sweeply Windows 버전 — 현황 진단과 계획"(2.2 정리 대상, 2.4 앱 목록, 3장 안전 규칙, 3.5 시험 계획).
- 맥 엔진(`sweeply-core`)과 코드를 나누지 않는다. 나누는 것은 약속(등급 · 분류 · 안전 규칙 · 시험 시나리오)이다.
- 약속 중 JSON으로 뽑아 둔 것(MCP 도구 스키마 · 등급 · 분류 문구 · 시간 한도)은 [`shared/contract/`](../shared/contract/README.md)에 있다. 맥 시험(`ContractTests`)이 Swift 정의와, Windows 시험(`McpContractTests`)이 C# 정의와 비교한다.

## 구조

```
sweeply-windows/
  Sweeply.slnx
  Directory.Build.props     경고=오류, src 아래에 BannedApiAnalyzers
  BannedSymbols.txt         File.Delete · Directory.Delete · Move · Process.Start … 금지
  src/Sweeply.Core/         UI 없는 라이브러리
    Safety/PathSyntax.cs    문자열 검사(UNC · 장치 경로 · ADS · .. · 예약 이름 거부)
    Safety/PathGuard.cs     핸들 기반 경로 검사
    Cleaning/Cleaner*.cs    지우기 · 휴지통 이동이 있는 유일한 곳
    Scanning/               JunkScanner · LargeFileScanner · AppInventory · FileWalker · UserLocations
  src/Sweeply.Scan/         sweeply-scan.exe (읽기 전용 CLI)
  src/Sweeply.Mcp/          sweeply-mcp.exe (stdio MCP 서버, NativeAOT) + AI 요청 확인 창(TaskDialogIndirect)
  src/Sweeply.Connect/      AI 연결: Claude Desktop · Cursor 설정 파일 등록 · 해제, Claude Code 명령
  src/Sweeply.Connect.Wpf/  AI 연결 페이지(화면 5-ai-connect) — 앱 본체에 끼울 UserControl
  tests/Sweeply.Core.Tests/ xUnit v3
  tests/Sweeply.Mcp.Tests/  MCP · 계약 · 확인 창 · AI 연결 시험(xUnit v3)
  tests/Sweeply.UiShots/    AI 연결 페이지 · 확인 창을 PrintWindow로 찍는 도구(솔루션 밖)
  tests/BannedApiCanary/    일부러 File.Delete를 부르는 프로젝트(CI가 RS0030으로 실패하는지 확인, 솔루션 밖)
  tests/Sweeply.AotSmoke/   NativeAOT 연기 시험(CI가 게시 · 실행: 스캐너 · WinRT 앱 목록 · IFileOperation, 솔루션 밖)
```

## 빌드 · 시험

```powershell
winget install Microsoft.DotNet.SDK.10
cd sweeply-windows
dotnet build Sweeply.slnx
dotnet test Sweeply.slnx
```

CI: `.github/workflows/windows.yml`(windows-latest) — 빌드, 시험(심볼릭 링크 · 실제 휴지통 · VHD 마운트 지점 · Cloud Files 가짜 동기화 루트 포함), 금지 API 카나리아, 러너에서 `sweeply-scan` 연기 시험, NativeAOT 게시 · 실행(`Sweeply.AotSmoke` · `sweeply-scan`).

NativeAOT를 로컬에서 게시하려면 Visual Studio의 "C++를 사용한 데스크톱 개발"(링커 + Windows SDK)이 필요하다. `Sweeply.Core`는 `IsAotCompatible`(트리밍 · AOT 분석기 경고 = 오류).

MSIX 앱 목록: 프레임워크 · 리소스 패키지는 목록에서 빼고, `Get-AppxPackage`의 `NonRemovable`과 같은 판정(시스템 서명 또는 `appxalluserstore.dll!IsPackageFamilyInUninstallBlocklist`)인 패키지는 제거 대상에서 뺀다(`UninstallKind.none`). 시험이 실제 패키지 전부에서 `Get-AppxPackage`와 하나도 다르지 않은지 확인한다.

## sweeply-scan (읽기 전용)

```powershell
sweeply-scan junk  [--json]
sweeply-scan large [--json] [--min-mb 100] [--root <프로필 안 폴더>] [--limit 50]
sweeply-scan apps  [--json] [--no-msix]
```

무엇도 지우거나 옮기지 않는다. CLI 소스 · 어셈블리가 `Cleaner`를 참조하지 않는지 시험이 확인한다. 파일 내용을 읽는 것은 브라우저 `Local State`(프로필 목록) 하나뿐이고, 나머지는 디렉터리 열거 정보(크기 · 속성 · 시각)만 쓴다.

## 안전 규칙(맥과 같은 약속, Windows 구현)

| 규칙 | 구현 |
| --- | --- |
| 지우는 코드는 한 곳 | `Cleaning/Cleaner*.cs`만. 지우기 P/Invoke(`SetFileInformationByHandle(FileDispositionInfoEx)`)와 `IFileOperation`은 그 파일 안의 private 선언. .NET 지우기 · 옮기기 API는 `BannedApiAnalyzers`가 빌드에서 금지(경고=오류), 억제(`RS0030`)는 시험이 금지 |
| 그 밖의 지우는 수단 | `CreateFile`은 private(`OpenNoFollow`만, 플래그 고정 — `FILE_FLAG_DELETE_ON_CLOSE` 불가). DELETE 접근은 PathGuard가 Cleaner용으로만 요청. WinRT `StorageFile` · `StorageFolder` · `IStorageItem`, `PackageManager.RemovePackageAsync` · `DeprovisionPackageForAllUsersAsync`, `File.Copy(덮어쓰기)`는 BannedSymbols로 금지(카나리아가 확인). `NtSetInformationFile` · `MoveFileWithProgress` · `ReplaceFile` · `ShellExecute` · `CreateProcess` · `DELETE_ON_CLOSE`는 저장소 grep 시험으로 Cleaner 밖에서 금지 |
| 임의 경로 금지 | 공개 입구는 `Clean(itemIds, JunkScanResult)` · `MoveToRecycleBin(fileIds, LargeFileScanResult)`뿐. 결과 객체는 위조될 수 있으므로 **허용 루트는 결과의 `Root`가 아니라 스캐너가 정한 고정 목록**(`JunkScanner.DeleteRootRules`)과 맞는 것만 쓰고, 목표는 그 루트의 바로 아래 항목이며 분류 규칙(썸네일 이름 · Temp 7일)을 정리 때 다시 만족해야 한다. 보호 폴더와 같거나 그 위인 루트는 거부(TEMP가 프로필 등을 가리키면 Temp를 쓰지 않음). `PathGuard.Open` · `ITrasher` · 바꿔 끼우는 Cleaner 생성자는 internal |
| 경로마다 검사 | `PathGuard`: 링크를 따라가지 않고 열어(`FILE_FLAG_OPEN_REPARSE_POINT`) `GetFinalPathNameByHandleW`로 최종 경로(8.3 · 대소문자 · subst · `\\?\` 풀림). 입력 · 최종 경로 양쪽 조상에 reparse point가 있으면 거부. 루트도 매번 같은 방식으로 확인(루트나 조상이 정션이면 그 루트를 안 씀). 루트 안인지는 대소문자 무시 비교 + 그 자리 폴더의 (볼륨 일련번호, 파일 ID)가 루트와 같은지 |
| 검사한 것을 지운다 | PathGuard가 연 그 핸들에 삭제 표시(POSIX 방식 · 읽기 전용 무시). 폴더 안 자식도 하나하나 열어 "부모의 지금 최종 경로 + 이름"과 같은지 확인 |
| 링크 | 정크 모드는 링크 자체만 지움(대상은 그대로), 휴지통 모드는 건너뜀 |
| 다른 볼륨 · 드라이브 | 고정 드라이브만, 루트와 같은 볼륨 일련번호만. 폴더 안 마운트 지점은 reparse point라 위 규칙으로 걸림 |
| 클라우드 동기화 폴더 | OneDrive(레지스트리 `Accounts\*\UserFolder` · 환경변수 · 알려진 폴더 · `OneDrive*`)와 그 밖의 동기화 루트(`HKLM\…\Explorer\SyncRootManager\*\UserSyncRoots` — Cloud Files API로 등록된 모든 공급자, Dropbox `info.json`, 프로필 바로 아래 Google Drive · My Drive · Box · iCloudDrive · Nextcloud 등 이름)를 모두 루트로 보고 그 아래는 열지도 지우지도 않음(`Scanning/CloudSyncRoots.cs`). 루트를 모르더라도 열거 정보의 속성(`RECALL_ON_DATA_ACCESS` · `RECALL_ON_OPEN` · `OFFLINE` · `PINNED` · `UNPINNED`)과 클라우드 reparse tag로 placeholder를 열기 전에 거름(내려받은 placeholder도 tag가 남아 걸림). 시험: Cloud Files API(`CfRegisterSyncRoot`)로 임시 폴더에 가짜 동기화 루트를 만들어 내려받기 콜백이 0회인지 확인 |
| 긴 경로 | 정리 대상(맨 위 항목)이 259자를 넘으면 "경로가 너무 김"으로 건너뜀. 지우는 폴더 안의 깊은 경로는 `\\?\`로 처리 |
| 보호 · 시스템 | 드라이브 루트, 프로필, AppData 셋, 알려진 폴더, Temp 자체, 허용 루트 자체는 거부. Windows 폴더 · `$Recycle.Bin` · `System Volume Information` 아래는 무조건 거부 |
| 휴지통(사용자 파일) | `IFileOperation`(STA, `[GeneratedComInterface]` 소스 생성 COM — NativeAOT 호환). **검사한 그 객체를 옮긴다**: 부모 폴더를 공유 삭제 없이 열어 고정(부모 · 조상 이름 바꾸기 · 정션 바꿔치기 불가) → 이동 직전 경로를 새로 열어 (볼륨 일련번호, 파일 ID)가 검사 때와 같은지, 검사한 핸들의 최종 경로가 그대로인지 확인(셸 항목을 만든 뒤 한 번 더) → 옮긴 뒤 검사한 핸들이 `$Recycle.Bin` 안을 가리키는지로 판정. 조용한 영구 삭제 3중 대응: ① 고정 드라이브 + `SHQueryRecycleBin` 성공 + 그룹 정책(`Policies\Explorer\NoRecycleFiles` · `RecycleBinSize`, HKCU · HKLM) · 예전 전역 설정 · 볼륨 설정(NukeOnDelete · MaxCapacity)상 휴지통이 받아 줄 때만(설정이 없으면 드라이브의 5%로 낮게 추정, 볼륨을 모르면 옮기지 않음) — 아니면 건너뛰고 이유를 보고 ② `FOFX_RECYCLEONDELETE` + `FOF_WANTNUKEWARNING` ③ 휴지통에 안 갔으면 결과에 "영구 삭제됨"으로 적음 |
| 실패는 건너뜀 | 공유 위반 → "사용 중", 접근 거부 → "권한 없음", 못 읽는 폴더 → 스캔 결과 `unreadable` |

## 정리 대상(1단계에서 스캔하는 것)

보고서 2.2를 따른다. 사용자 임시 파일(마지막 수정 7일 넘은 것만, 안쪽 최근 수정까지 봄), 브라우저 캐시(Chrome · Edge · Whale · Brave · Vivaldi — 프로필은 `Local State`에서, Firefox `cache2`), 앱 캐시(알려진 Electron 앱 허용 목록), INetCache, 썸네일(`thumbcache_*.db`만), 셰이더, 사용자 크래시 덤프, 개발 캐시(npm · Yarn · pip · uv · Gradle · NuGet · Cargo · Go · Playwright · `~\.cache` 도구 허용 목록; 환경변수로 옮긴 위치와 pnpm 저장소는 안내만), 휴지통 용량(`SHQueryRecycleBin`, 1단계는 용량만), 관리자 항목(안내만), Docker · WSL 디스크(안내만).

## sweeply-mcp (MCP 도우미)

```powershell
sweeply-mcp            # stdio MCP 서버(AI 앱이 띄운다)
sweeply-mcp --check    # 확인 창을 띄울 수 있는지(공용 컨트롤 v6 · 세션)만 알려 줌
sweeply-mcp --version
```

- 입력: 한 줄에 메시지 하나. 중복 키 · 잘못된 JSON은 그 줄만 -32700으로 답하고 서버는 계속 돈다(요청 처리 중 예외도 그 요청만 -32603).
- 도구 8개(`get_disk_status` · `scan_junk` · `find_large_files` · `list_apps` · `get_app_removal_plan` · `clean_junk` · `move_files_to_trash` · `uninstall_app`)는 맥과 같은 이름 · 인자 · 출력 모양 · 주석이다(`shared/contract/mcp.json`). 설명과 `instructions`는 `shared/contract/platforms/windows.json`. `scan_junk`의 `category`는 Windows 분류(`junk-categories.json`에서 `windows`가 붙은 것).
- 읽기 도구는 `Sweeply.Core` 스캐너(`JunkScanner` · `LargeFileScanner` · `AppInventory`)를 쓴다. `find_large_files`의 `folder`는 프로필 안만(`~\Downloads` · `%USERPROFILE%\Videos` · `Downloads`).
- 지우는 도구는 맥과 같다: 이 프로세스의 스캔 ID + 항목 ID만 받는다(경로 · 다른 스캔의 ID 거부) → 미리보기와 일회용 토큰(5분, 선택에 묶임) → **확인 창** → `Cleaner`(PathGuard). 취소 · 시간 초과 뒤 10초는 재요청 거부. 정크는 바로 삭제, 큰 파일은 휴지통.
- `uninstall_app`은 앱 제거 엔진이 들어올 때까지 **늘 거부**한다(토큰도 확인 창도 없음). `get_app_removal_plan`은 읽기 전용으로 제거 방식만 알려 준다.
- NativeAOT: CI가 `dotnet publish src/Sweeply.Mcp -c Release -r win-x64`로 게시하고 `--check`와 stdio 연기 시험을 돌린 뒤 `sweeply-mcp-win-x64` 아티팩트로 올린다.

### AI 요청 확인 창

- Windows 기본 대화 상자(`TaskDialogIndirect`, 공용 컨트롤 v6 — 매니페스트로 씀)를 `sweeply-mcp.exe`가 직접 띄운다. 문구는 화면 5b-mcp-confirm과 같다.
- **기본 단추 · Enter · Esc · 닫기는 취소.** "지우기"는 창이 실제로 뜬 뒤 1초 동안 눌리지 않는다. 확인 창의 큰 파일 경로는 가운데 폴더만 줄이고 **파일 이름은 자르지 않는다**. 맨 위(`HWND_TOPMOST`)에 뜨고, 남은 시간을 매초 보여 주며 **40초**(약속 `confirmationTimeoutSeconds`) 뒤 스스로 취소한다. 창이 닫히지 않아도 55초 뒤에는 취소로 본다.
- 승인은 대화 상자가 성공을 돌려주고 누른 단추가 "지우기"이며 시간 초과가 아닐 때뿐이다(`TaskDialogConfirmer.Interpret`). 오류 · 예외 · 모르는 단추는 모두 승인이 아니다. `ConfirmationOutcome`의 기본값(0)은 `Unavailable`(거부)이다. 실행 파일에는 다른 확인자가 없다(시험이 리플렉션 · 소스로 확인).
- **비대화형 세션은 무조건 거부**(`Sweeply.Core/Safety/InteractiveSession.cs`): 세션 0(서비스), SSH(`SSH_CONNECTION` 등), 연결 안 된(끊긴 원격) 세션, 보이지 않는 창 스테이션, 입력 데스크톱을 못 엶(잠금 화면 · UAC 보안 데스크톱), 이 프로세스의 데스크톱이 입력 데스크톱이 아님. 판정에 실패해도 거부. 창을 띄우지 않고 `status: refused`를 돌려준다.

### 비대화형 세션의 휴지통 정책

- **비대화형 세션(서비스 · SSH · 끊긴 원격 · 잠금 화면, 판정 실패 포함)에서는 휴지통으로 옮기지 않고 그 항목을 건너뛴다**(`ShellTrasher.NonInteractiveSkipReason`). 영구 삭제 경고를 볼 사람이 없고, 경고를 끄면 셸의 `PreDeleteItem` 플래그(`TSF_DELETE_RECYCLE_IF_POSSIBLE`)라는 확인되지 않은 동작에 기대게 되기 때문이다. 사전 판정(`CanRecycle`), 셸 작업을 만들기 전, `PerformOperations` 바로 앞 — 세 번 확인한다(승인 뒤 화면이 잠겨도 옮기지 않음).
- 대화형 세션에서는 `FOF_WANTNUKEWARNING`을 켜고, ① 사전 판정, ② `PreDeleteItem` 취소, ③ 옮긴 뒤 객체 기준 판정이 그대로 겹으로 남는다.
- MCP에서는 비대화형 세션이면 확인 창 단계에서 먼저 거부되므로 `Cleaner`까지 가지 않는다.

### 다른 프로그램이 "지우기"를 대신 누르는 위험

- 완화: 확인 창과 그 자식 창(TaskDialog의 DirectUI 창)을 서브클래싱해 누름 입력(마우스 단추 · 키 · 펜/터치)이 올 때마다 `GetCurrentInputMessageSource`로 출처를 적는다. "지우기"는 **1초 안의 마지막 누름 입력이 하드웨어(`IMO_HARDWARE`)이고 확인 창이 앞(foreground)에 있을 때만** 받는다. `TDM_CLICK_BUTTON` · `BM_CLICK` · UI Automation `Invoke`(입력 없음)와 `SendInput`(주입 입력)은 무시하고 창 아래에 "다른 프로그램이 누른 것은 무시했어요"라고 보여 준다. (TaskDialog는 단추 알림을 입력 처리 밖에서 보내므로 알림 안에서 출처를 읽으면 늘 "출처 없음"이다 — CI에서 확인함.) 시험: 실제 창에 보낸 메시지 · UIA Invoke(화면이 있는 세션), 주입 마우스 클릭이 `IMO_INJECTED`로 기록되고 무시되는지(CI).
- 남는 위험: ⓪ 사람이 확인 창에서 키 · 마우스를 누른 직후 1초 안에 다른 프로그램이 `TDM_CLICK_BUTTON`을 보내면 받아들여진다. ① 같은 사용자 권한의 프로그램은 Sweeply를 거치지 않고 직접 파일을 지울 수 있다(확인 창은 셸이 없는 MCP 클라이언트를 막는 장치다). ② 드라이버 수준 입력 장치 흉내(가상 HID)나 원격 데스크톱 클라이언트의 입력은 하드웨어 입력으로 보인다. ③ 같은 무결성 수준끼리는 UIPI가 막아 주지 않는다(관리자 권한 없이 설치하므로 창을 더 높은 수준에 둘 수 없다). ④ 화상 키보드 · 일부 접근성 도구(주입 입력)로는 "지우기"를 누를 수 없다(취소는 된다).
- 마우스로 누르면 창이 앞으로 오므로 사람이 쓰는 데는 차이가 없다.

## AI 연결

`Sweeply.Connect.McpConnector`가 등록 · 해제한다. 실행 파일 기본 위치는 `%LOCALAPPDATA%\Programs\Sweeply\sweeply-mcp.exe`.

| 앱 | 설정 | 방법 |
| --- | --- | --- |
| Claude Desktop(일반 설치) | `%APPDATA%\Claude\claude_desktop_config.json` | 앱이 직접 등록 · 해제 |
| Claude Desktop(스토어 MSIX) | `%LOCALAPPDATA%\Packages\Claude_*\LocalCache\Roaming\Claude\claude_desktop_config.json`(가상화된 사본이 있을 때) | 있는 곳 모두에 같이. 가상 사본이 없으면 실제 `%APPDATA%\Claude`(이 PC의 스토어판 18.x가 그렇다) |
| Cursor | `%USERPROFILE%\.cursor\mcp.json` | 앱이 직접 |
| Claude Code | `%USERPROFILE%\.claude.json`(읽기만) | `claude mcp add --scope user sweeply -- "<exe>"` 명령을 보여 주고 복사. 앱은 프로세스를 실행하지 않는다(BannedSymbols의 `Process.Start` 금지) |

- 쓰기 전에 원본을 같은 폴더에 백업(`…json.sweeply-backup-날짜`, 덮어쓰지 않음). 다른 서버 항목 · 다른 설정 · 키 순서 · BOM · 줄바꿈은 그대로.
- JSON이 깨졌으면(주석 · 끝 쉼표 · 맨 위가 객체가 아님 · `mcpServers`가 객체가 아님) 손대지 않는다. 여러 파일 중 하나라도 깨졌으면 아무것도 고치지 않는다.
- **원자적으로 쓴다**(`AtomicConfigWrite`): 같은 폴더의 임시 파일(`*.sweeply-tmp-*`)에 다 쓰고 디스크까지 내린 뒤 `ReplaceFileW`로 한 번에 바꾼다(새 파일은 `MoveFileExW`, 덮어쓰지 않음). 바꾸기 직전 내용이 처음 읽은 것과 같은지 확인한다. 실패하면 원래 파일은 그대로이고 임시 파일은 치운다. 이 파일이 "지우기 · 옮기기는 Cleaner만" 규칙의 유일한 예외이고, 시험(`SafetyRulesTests`)이 쓰는 API(`ReplaceFile` · `MoveFileEx` · 자기 임시 파일만 `DeleteFile`)를 고정한다.
- 중복 키가 있는 JSON도 "깨진 파일"로 보고 손대지 않는다. 어느 한 앱의 설정에서 오류가 나도 그 앱만 "설정을 읽을 수 없음"으로 보이고 페이지는 계속 돈다.
- 다른 위치의 `sweeply` 항목을 바꿀 때는 `command` · `args`만 바꾸고 `env` 같은 다른 키는 둔다.

### AI 연결 페이지 붙이기(앱 본체)

`Sweeply.Connect.Wpf.AiConnectView`는 독립 UserControl이다. 앱 본체에서:

1. 앱 프로젝트에 `<ProjectReference Include="..\Sweeply.Connect.Wpf\Sweeply.Connect.Wpf.csproj" />`.
2. 탐색의 "AI 연결" 항목이 고를 때 `new AiConnectView(new McpConnector(ConnectPaths.Current, Path.Combine(AppContext.BaseDirectory, "sweeply-mcp.exe")))`를 페이지 자리에 넣는다.
3. 색은 Fluent 테마 리소스(`TextFillColorPrimaryBrush` · `CardBackgroundFillColorDefaultBrush` 등)만 쓰므로 `Application.ThemeMode`를 따른다. 글꼴은 Segoe UI Variable Text → Segoe UI → Malgun Gothic.
4. 설치 스크립트가 `sweeply-mcp.exe`를 `Sweeply.exe` 옆에 둔다.

화면 확인: `tests/Sweeply.UiShots`(솔루션 밖)를 빌드해 `Sweeply.UiShots.exe --screen ai|confirm --theme light|dark --out x.png`. AI 연결 화면은 임시 폴더의 가짜 사용자 폴더를 쓰고, 확인 창은 찍은 뒤 '취소'를 눌러 닫는다.
