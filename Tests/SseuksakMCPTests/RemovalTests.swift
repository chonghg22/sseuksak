import Foundation
import Testing
@testable import SseuksakCore
@testable import SseuksakMCP

@Suite("미리보기 · 확인 토큰")
struct TokenTests {
    /// 사용자 캐시 하나를 고른 정리 인자
    func cacheArgs(_ h: FakeHome) throws -> (JSONValue, String) {
        _ = try h.initialize()
        let scan = try h.scanJunk()
        let scanID = try #require(scan["scan_id"]?.stringValue)
        let id = try h.junkID(scan, name: "com.example.app")
        return (["scan_id": .string(scanID), "item_ids": h.ids([id])], id)
    }

    @Test func 토큰_없이_부르면_미리보기만() throws {
        let h = try FakeHome()
        let (args, _) = try cacheArgs(h)
        let preview = try h.structured("clean_junk", args)
        #expect(preview["status"] == "preview")
        #expect(preview["item_count"] == 1)
        #expect(preview["total_bytes"]?.intValue ?? 0 > 0)
        #expect(preview["warnings"]?.arrayValue?.isEmpty == false)
        #expect(preview["confirm_token"]?.stringValue?.hasPrefix("ct_") == true)
        #expect(preview["confirm_call_arguments"]?["confirm_token"] == preview["confirm_token"])
        // 아무것도 지우지 않았고 확인 창도 띄우지 않았다
        #expect(h.exists("Library/Caches/com.example.app/cache.bin"))
        #expect(h.confirmer.requests.isEmpty)
    }

    @Test func 토큰과_함께_부르면_확인_창을_거쳐_실행() throws {
        let h = try FakeHome()
        let (args, _) = try cacheArgs(h)
        let token = try #require(try h.structured("clean_junk", args)["confirm_token"])
        let done = try h.structured("clean_junk", args.setting("confirm_token", token))
        #expect(done["status"] == "done")
        #expect(done["processed_count"]?.intValue ?? 0 > 0)
        #expect(!h.exists("Library/Caches/com.example.app/cache.bin"))
        // 폴더 자체는 남긴다
        #expect(h.exists("Library/Caches/com.example.app"))
        #expect(h.confirmer.requests.count == 1)
        h.expectOutsideUntouched()
    }

    @Test func 모르는_토큰() throws {
        let h = try FakeHome()
        let (args, _) = try cacheArgs(h)
        _ = try h.structured("clean_junk", args)
        let text = try h.errorText("clean_junk", args.setting("confirm_token", "ct_0000"))
        #expect(text.contains("unknown, expired or already used"))
        #expect(h.exists("Library/Caches/com.example.app/cache.bin"))
        #expect(h.confirmer.requests.isEmpty)
    }

    @Test func 만료된_토큰() throws {
        let h = try FakeHome()
        let (args, _) = try cacheArgs(h)
        let token = try #require(try h.structured("clean_junk", args)["confirm_token"])
        h.clock.advance(5 * 60 + 1)
        let text = try h.errorText("clean_junk", args.setting("confirm_token", token))
        #expect(text.contains("unknown, expired or already used"))
        #expect(h.exists("Library/Caches/com.example.app/cache.bin"))
        #expect(h.confirmer.requests.isEmpty)
    }

    @Test func 다시_쓴_토큰() throws {
        let h = try FakeHome(confirm: .cancelled)
        let (args, _) = try cacheArgs(h)
        let token = try #require(try h.structured("clean_junk", args)["confirm_token"])
        let first = try h.structured("clean_junk", args.setting("confirm_token", token))
        #expect(first["status"] == "cancelled")
        h.confirmer.set(.approved)
        h.clock.advance(60) // 취소 뒤 쉬는 시간이 지났다
        let text = try h.errorText("clean_junk", args.setting("confirm_token", token))
        #expect(text.contains("already used"))
        #expect(h.exists("Library/Caches/com.example.app/cache.bin"))
        #expect(h.confirmer.requests.count == 1)
    }

    @Test func 다른_선택에는_쓸_수_없다() throws {
        let h = try FakeHome()
        let (args, _) = try cacheArgs(h)
        let scan = try h.scanJunk()
        let token = try #require(try h.structured("clean_junk", args)["confirm_token"])
        // 같은 토큰으로 항목을 늘리면 거부(그리고 토큰은 써 버린 것으로)
        let logs = try h.junkID(scan, name: "ExampleLogs")
        let otherScanArgs: JSONValue = ["scan_id": scan["scan_id"]!, "item_ids": h.ids([logs]), "confirm_token": token]
        #expect(try h.errorText("clean_junk", otherScanArgs).contains("does not match"))
        #expect(try h.errorText("clean_junk", args.setting("confirm_token", token)).contains("already used"))
        #expect(h.exists("Library/Caches/com.example.app/cache.bin"))
        #expect(h.exists("Library/Logs/ExampleLogs/run.log"))
        #expect(h.confirmer.requests.isEmpty)
    }

    @Test func allow_caution을_바꾸면_다른_선택() throws {
        let h = try FakeHome()
        let (args, _) = try cacheArgs(h)
        let token = try #require(try h.structured("clean_junk", args)["confirm_token"])
        let changed = args.setting("allow_caution", true).setting("confirm_token", token)
        #expect(try h.errorText("clean_junk", changed).contains("does not match"))
        #expect(h.confirmer.requests.isEmpty)
    }

    @Test func 다른_도구의_토큰() throws {
        let h = try FakeHome()
        let (args, _) = try cacheArgs(h)
        let files = try h.structured("find_large_files", ["min_size_mb": 1])
        let fileID = try #require(files["files"]?.arrayValue?.first?["id"])
        let fileArgs: JSONValue = ["scan_id": files["scan_id"]!, "file_ids": [fileID]]
        let fileToken = try #require(try h.structured("move_files_to_trash", fileArgs)["confirm_token"])
        #expect(try h.errorText("clean_junk", args.setting("confirm_token", fileToken)).contains("does not match"))
        #expect(h.confirmer.requests.isEmpty)
    }
}

@Suite("등급 · ID 규칙")
struct RuleTests {
    @Test func 주의_항목은_allow_caution이_있어야() throws {
        let h = try FakeHome()
        _ = try h.initialize()
        let scan = try h.scanJunk()
        let npm = try h.junkID(scan, name: "npm 캐시")
        let trash = try h.junkID(scan, name: "휴지통 비우기")
        let args: JSONValue = ["scan_id": scan["scan_id"]!, "item_ids": h.ids([npm, trash])]
        #expect(try h.errorText("clean_junk", args).contains("allow_caution: true"))
        // 기본 선택에는 주의 항목이 없다
        let defaults = scan["default_item_ids"]?.arrayValue ?? []
        #expect(!defaults.contains(.string(npm)) && !defaults.contains(.string(trash)))
        // allow_caution을 주면 미리보기에 경고가 나오고, 확인 창에도 경고가 간다
        let preview = try h.structured("clean_junk", args.setting("allow_caution", true))
        let warnings = preview["warnings"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(warnings.contains { $0.contains("npm 캐시") })
        #expect(warnings.contains { $0.contains("휴지통 비우기") })
        let done = try h.structured("clean_junk", args.setting("allow_caution", true).setting("confirm_token", preview["confirm_token"]!))
        #expect(done["status"] == "done")
        #expect(h.confirmer.requests.first?.warnings.count == 2)
        #expect(!h.exists(".npm/_cacache/content"))
        #expect(!h.exists(".Trash/old.txt"))
        #expect(h.exists(".npm/_cacache"))
        #expect(h.exists(".Trash"))
    }

    @Test func 안내만_항목은_지울_수_없다() throws {
        let h = try FakeHome()
        _ = try h.initialize()
        let scan = try h.scanJunk()
        let docker = try h.junkID(scan, name: "Docker Desktop 데이터")
        let args: JSONValue = ["scan_id": scan["scan_id"]!, "item_ids": h.ids([docker]), "allow_caution": true]
        #expect(try h.errorText("clean_junk", args).contains("info_only"))
        #expect(h.exists("Library/Containers/com.docker.docker/Data/disk.img"))
    }

    @Test func 모르는_ID와_다른_스캔의_ID() throws {
        let h = try FakeHome()
        _ = try h.initialize()
        let first = try h.scanJunk()
        let second = try h.scanJunk()
        let id = try h.junkID(first, name: "com.example.app")
        // 다른 스캔의 ID
        let mixed: JSONValue = ["scan_id": second["scan_id"]!, "item_ids": h.ids([id])]
        #expect(try h.errorText("clean_junk", mixed).contains("belongs to a different scan"))
        // 모르는 ID · 경로를 ID처럼 넣은 것
        let tag = id.split(separator: "@").last.map(String.init) ?? ""
        for bogus in ["j999@\(tag)", "~/Library/Caches/com.example.app", "/Users"] {
            let args: JSONValue = ["scan_id": first["scan_id"]!, "item_ids": h.ids([bogus])]
            #expect(try h.errorText("clean_junk", args).contains("Rejected"), "\(bogus)")
        }
        // 섞여 있으면 전부 거부
        let partly: JSONValue = ["scan_id": first["scan_id"]!, "item_ids": h.ids([id, "j999@\(tag)"])]
        #expect(try h.errorText("clean_junk", partly).contains("not in this result"))
        #expect(h.exists("Library/Caches/com.example.app/cache.bin"))
        #expect(h.confirmer.requests.isEmpty)
    }

    @Test func 모르는_스캔과_다른_종류의_스캔() throws {
        let h = try FakeHome()
        _ = try h.initialize()
        let unknown: JSONValue = ["scan_id": "junk_ffffffffffffffffffffffff", "item_ids": ["j1@ffffff"]]
        #expect(try h.errorText("clean_junk", unknown).contains("Unknown or expired scan_id"))
        let files = try h.structured("find_large_files", ["min_size_mb": 1])
        let fileID = try #require(files["files"]?.arrayValue?.first?["id"])
        let wrongKind: JSONValue = ["scan_id": files["scan_id"]!, "item_ids": [fileID]]
        #expect(try h.errorText("clean_junk", wrongKind).contains("needs a result from scan_junk"))
        #expect(h.exists("Movies/big.mov"))
    }

    @Test func 스캔은_30분_뒤에_버린다() throws {
        let h = try FakeHome()
        _ = try h.initialize()
        let scan = try h.scanJunk()
        let id = try h.junkID(scan, name: "com.example.app")
        h.clock.advance(30 * 60 + 1)
        let args: JSONValue = ["scan_id": scan["scan_id"]!, "item_ids": h.ids([id])]
        #expect(try h.errorText("clean_junk", args).contains("Unknown or expired"))
    }

    @Test func 이미_처리한_항목() throws {
        let h = try FakeHome()
        _ = try h.initialize()
        let scan = try h.scanJunk()
        let id = try h.junkID(scan, name: "com.example.app")
        let args: JSONValue = ["scan_id": scan["scan_id"]!, "item_ids": h.ids([id])]
        let token = try #require(try h.structured("clean_junk", args)["confirm_token"])
        #expect(try h.structured("clean_junk", args.setting("confirm_token", token))["status"] == "done")
        #expect(try h.errorText("clean_junk", args).contains("already processed"))
    }

    @Test func 실행_중인_앱은_제거_거부() throws {
        let h = try FakeHome()
        _ = try h.initialize()
        h.setRunning(["Example.app"])
        let plan = try h.structured("get_app_removal_plan", ["bundle_id": "com.example.app"])
        #expect(plan["app"]?["running"] == true)
        let args: JSONValue = ["plan_id": plan["plan_id"]!, "item_ids": plan["default_item_ids"]!]
        #expect(try h.errorText("uninstall_app", args).contains("is running"))
        // 미리보기 뒤에 앱이 켜져도 거부
        h.setRunning([])
        let token = try #require(try h.structured("uninstall_app", args)["confirm_token"])
        h.setRunning(["Example.app"])
        #expect(try h.errorText("uninstall_app", args.setting("confirm_token", token)).contains("is running"))
        #expect(h.exists("Applications/Example.app"))
        #expect(h.confirmer.requests.isEmpty)
    }

    @Test func 이름만_같은_폴더는_주의() throws {
        let h = try FakeHome()
        _ = try h.initialize()
        let plan = try h.structured("get_app_removal_plan", ["name": "Example"])
        let items = try #require(plan["items"]?.arrayValue)
        let byName = try #require(items.first { $0["match"] == "app_name" })
        #expect(byName["grade"] == "caution")
        #expect(byName["selected_by_default"] == false)
        // 번들 ID가 정확히 같은 것만 잡는다(.helper는 아님)
        #expect(!items.contains { $0["path"]?.stringValue?.contains("helper") == true })
        let args: JSONValue = ["plan_id": plan["plan_id"]!, "item_ids": [byName["id"]!]]
        #expect(try h.errorText("uninstall_app", args).contains("allow_caution"))
    }
}

@Suite("확인 창")
struct ConfirmationTests {
    func prepare(_ h: FakeHome) throws -> JSONValue {
        let scan = try h.scanJunk()
        let args: JSONValue = ["scan_id": scan["scan_id"]!, "item_ids": scan["default_item_ids"]!]
        let token = try #require(try h.structured("clean_junk", args)["confirm_token"])
        return args.setting("confirm_token", token)
    }

    @Test(arguments: [ConfirmationOutcome.cancelled, .timedOut])
    func 취소하면_아무것도_지우지_않는다(outcome: ConfirmationOutcome) throws {
        let h = try FakeHome(confirm: outcome)
        _ = try h.initialize()
        let before = snapshot(h.base)
        let result = try h.structured("clean_junk", try prepare(h))
        #expect(result["status"] == "cancelled")
        #expect(snapshot(h.base) == before)
        // 바로 다시 확인 창을 띄우지 않는다
        let again = try prepare(h)
        #expect(try h.errorText("clean_junk", again).contains("just cancelled"))
        #expect(h.confirmer.requests.count == 1)
    }

    @Test func 화면이_없으면_거부() throws {
        let h = try FakeHome(confirm: .unavailable("화면 없음"))
        _ = try h.initialize()
        let before = snapshot(h.base)
        let result = try h.call("clean_junk", try prepare(h))
        #expect(result["isError"] == true)
        #expect(result["structuredContent"]?["status"] == "refused")
        #expect(snapshot(h.base) == before)
    }

    @Test func 확인_창에_AI_앱_이름과_내용() throws {
        let h = try FakeHome(confirm: .cancelled)
        _ = try h.initialize(client: "Claude Desktop")
        _ = try h.structured("clean_junk", try prepare(h))
        let request = try #require(h.confirmer.requests.first)
        #expect(request.clientName == "Claude Desktop")
        #expect(request.permanent)
        #expect(request.confirmLabel == "지우기")
        #expect(request.message.contains("「Claude Desktop」"))
        #expect(request.message.contains("되돌릴 수 없음"))
        #expect(request.message.contains("\(Int(request.timeout))초"))
        #expect(request.lines.contains { $0.contains("com.example.app") })
    }

    @Test func 지금_규격은_요청의_clientInfo를_쓴다() throws {
        let h = try FakeHome(confirm: .cancelled)
        let scan = try h.structured("scan_junk", ["limit": 1000], modern: true)
        let args: JSONValue = ["scan_id": scan["scan_id"]!, "item_ids": scan["default_item_ids"]!]
        let token = try #require(try h.structured("clean_junk", args, modern: true)["confirm_token"])
        _ = try h.structured("clean_junk", args.setting("confirm_token", token), modern: true)
        #expect(h.confirmer.requests.first?.clientName == "Modern Client")
    }

    @Test func 이름을_다듬는다() {
        #expect(ToolKit.displayName(nil) == ToolKit.unnamedClient)
        #expect(ToolKit.displayName("  \n ") == ToolKit.unnamedClient)
        #expect(ToolKit.displayName("Evil\u{202E}\nApp") == "EvilApp")
        #expect(ToolKit.displayName(String(repeating: "x", count: 100)).count == 61)
    }

    @Test func 확인_창_본문() {
        let request = ConfirmationRequest(clientName: "Cursor", actionTitle: "큰 파일 휴지통 이동", confirmLabel: "휴지통으로 옮기기",
                                          permanent: false, lines: (1...12).map { "파일 \($0)" }, itemCount: 12,
                                          totalBytes: 3_500_000_000, warnings: [], timeout: 40)
        #expect(request.message.contains("「Cursor」"))
        #expect(request.message.contains("휴지통으로 옮기려고"))
        #expect(request.message.contains("3.5 GB"))
        #expect(request.message.contains("… 외 4개"))
        #expect(request.message.contains("40초"))
    }
}

@Suite("가짜 홈 끝-끝")
struct MCPEndToEndTests {
    @Test func 스캔_미리보기_실행() throws {
        let h = try FakeHome()
        _ = try h.initialize(client: "E2E")
        let outsideBefore = snapshot(h.outside)

        // 1. 정크: 기본 선택(안전)만
        let scan = try h.scanJunk()
        #expect(scan["skipped_unreadable"] == [])
        let paths = scan["items"]?.arrayValue?.compactMap { $0["path"]?.stringValue } ?? []
        #expect(paths.allSatisfy { $0.hasPrefix("~/") }, "\(paths)")
        let junkArgs: JSONValue = ["scan_id": scan["scan_id"]!, "item_ids": scan["default_item_ids"]!]
        let junkPreview = try h.structured("clean_junk", junkArgs)
        #expect(h.exists("Library/Caches/com.example.app/cache.bin"))
        let junkDone = try h.structured("clean_junk", junkArgs.setting("confirm_token", junkPreview["confirm_token"]!))
        #expect(junkDone["status"] == "done")
        #expect(junkDone["freed_bytes"]?.intValue ?? 0 > 0)
        #expect(!h.exists("Library/Caches/com.example.app/cache.bin"))
        #expect(!h.exists("Library/Logs/ExampleLogs/run.log"))
        // 캐시 안의 링크는 링크만 지우고 바깥은 그대로
        #expect(!h.exists("Library/Caches/com.other.tool/escape"))
        // 주의 · 안내 항목은 그대로
        #expect(h.exists(".npm/_cacache/content/blob"))
        #expect(h.exists(".Trash/old.txt"))
        #expect(h.exists("Library/Containers/com.docker.docker/Data/disk.img"))

        // 2. 큰 파일: 휴지통(가짜)으로
        let files = try h.structured("find_large_files", ["min_size_mb": 1, "folder": "~"])
        #expect(files["total_files"] == 2)
        let mov = try #require(files["files"]?.arrayValue?.first { $0["name"] == "big.mov" })
        #expect(mov["path"] == "~/Movies/big.mov")
        let fileArgs: JSONValue = ["scan_id": files["scan_id"]!, "file_ids": [mov["id"]!]]
        let filePreview = try h.structured("move_files_to_trash", fileArgs)
        let fileDone = try h.structured("move_files_to_trash", fileArgs.setting("confirm_token", filePreview["confirm_token"]!))
        #expect(fileDone["status"] == "done")
        #expect(!h.exists("Movies/big.mov"))
        #expect(h.exists("Downloads/installer.dmg"))
        let trashed = (try? FileManager.default.contentsOfDirectory(atPath: h.trash.path)) ?? []
        #expect(trashed.contains("big.mov"))

        // 3. 앱 제거: 기본 선택(앱 + 번들 ID 일치)
        let apps = try h.structured("list_apps")
        #expect(apps["apps"]?.arrayValue?.first?["bundle_id"] == "com.example.app")
        #expect(apps["apps"]?.arrayValue?.first?["running"] == false)
        let plan = try h.structured("get_app_removal_plan", ["bundle_id": "com.example.app"])
        let planArgs: JSONValue = ["plan_id": plan["plan_id"]!, "item_ids": plan["default_item_ids"]!]
        let planPreview = try h.structured("uninstall_app", planArgs)
        let planDone = try h.structured("uninstall_app", planArgs.setting("confirm_token", planPreview["confirm_token"]!))
        #expect(planDone["status"] == "done")
        #expect(!h.exists("Applications/Example.app"))
        #expect(!h.exists("Library/Application Support/com.example.app"))
        #expect(!h.exists("Library/Preferences/com.example.app.plist"))
        // 이름만 같은 폴더 · 비슷한 번들 ID는 그대로
        #expect(h.exists("Library/Application Support/Example/legacy.dat"))
        #expect(h.exists("Library/Application Support/com.example.app.helper/keep.dat"))

        // 확인 창은 세 번, 모두 이 AI 앱 이름으로
        #expect(h.confirmer.requests.map(\.clientName) == ["E2E", "E2E", "E2E"])
        // 바깥 표식 그대로
        h.expectOutsideUntouched()
        #expect(snapshot(h.outside) == outsideBefore)
    }

    @Test func 디스크_상태와_앱_목록_정렬() throws {
        let h = try FakeHome()
        _ = try h.initialize()
        let disk = try h.structured("get_disk_status")
        #expect(disk["total_bytes"]?.intValue ?? 0 > 0)
        #expect(disk["total"]?.stringValue?.isEmpty == false)
        let bySize = try h.structured("list_apps", ["sort": "size", "query": "exam"])
        #expect(bySize["total_apps"] == 1)
        #expect(bySize["apps"]?.arrayValue?.first?["size_bytes"]?.intValue ?? 0 > 0)
        let none = try h.structured("list_apps", ["query": "zzz-none"])
        #expect(none["total_apps"] == 0)
        #expect(try h.errorText("get_app_removal_plan", ["name": "Nope"]).contains("No installed app"))
    }

    @Test func 결과가_길면_자르고_전체_개수를() throws {
        let h = try FakeHome()
        _ = try h.initialize()
        let scan = try h.structured("scan_junk", ["limit": 1])
        #expect(scan["returned_items"] == 1)
        #expect(scan["total_items"]?.intValue ?? 0 > 1)
        #expect(scan["summary"]?.stringValue?.contains("Showing the 1 largest") == true)
        let files = try h.structured("find_large_files", ["min_size_mb": 1, "limit": 1])
        #expect(files["returned_files"] == 1)
        #expect(files["total_files"] == 2)
    }
}

/// 폴더 아래 모든 항목의 상태(종류 · 크기 · 링크 대상)
func snapshot(_ root: URL) -> [String: String] {
    var result: [String: String] = [:]
    func walk(_ dir: URL, _ rel: String) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in names.sorted() {
            let child = dir.appendingPathComponent(name)
            let key = rel.isEmpty ? name : rel + "/" + name
            var st = stat()
            guard lstat(child.path, &st) == 0 else { continue }
            switch st.st_mode & S_IFMT {
            case S_IFLNK: result[key] = "link:" + ((try? FileManager.default.destinationOfSymbolicLink(atPath: child.path)) ?? "?")
            case S_IFDIR: result[key] = "dir"; walk(child, key)
            default: result[key] = "file:\(st.st_size)"
            }
        }
    }
    walk(root, "")
    return result
}
