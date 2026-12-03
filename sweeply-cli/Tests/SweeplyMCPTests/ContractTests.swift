import Foundation
import Testing
@testable import SweeplyCore
@testable import SweeplyMCP

/// `shared/contract/*.json`(맥 · Windows가 같이 지키는 약속)과 Swift 정의가 같은지 본다.
///
/// 어긋나면 한쪽만 바뀐 것이다. 일부러 바꿨다면 JSON과 Swift를 같이 고친다(실패 메시지에 Swift 쪽 값이 나온다).
/// Swift는 이 JSON을 읽지 않는다(실행 파일 동작은 그대로). 시험만 소스 폴더에서 읽는다.
@Suite("공유 약속(shared/contract)")
struct ContractTests {
    /// <저장소>/sweeply-cli/Tests/SweeplyMCPTests/ContractTests.swift → <저장소>/shared/contract
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/contract", isDirectory: true)

    static func load(_ name: String) throws -> JSONValue {
        let data = try Data(contentsOf: folder.appendingPathComponent(name))
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }

    static func strings(_ value: JSONValue?) -> [String] { value?.arrayValue?.compactMap(\.stringValue) ?? [] }

    /// 맥이 쓰는 분류(약속 파일의 순서대로)
    static func macCategories() throws -> [JSONValue] {
        let all = try #require(try load("junk-categories.json")["categories"]?.arrayValue)
        return all.filter { $0["platforms"]?.arrayValue?.contains("macos") == true }
    }

    // MARK: MCP

    @Test func 도구_정의가_약속과_같다() throws {
        let mcp = try Self.load("mcp.json")
        let macos = try Self.load("platforms/macos.json")
        let shared = try #require(mcp["tools"]?.arrayValue)
        let actual = ToolDefinitions.all()
        #expect(actual.compactMap { $0["name"]?.stringValue } == shared.compactMap { $0["name"]?.stringValue })

        let categoryIDs = try Self.macCategories().compactMap { $0["id"]?.stringValue }
        for (swiftTool, common) in zip(actual, shared) {
            let name = try #require(common["name"]?.stringValue)
            // 공통 부분 + 플랫폼 글(description) + 플랫폼 분류 목록(scan_junk의 category enum)
            var expected = common.setting("description", try #require(macos["toolDescriptions"]?[name], "\(name) 설명 없음"))
            if name == "scan_junk" {
                let schema = try #require(expected["inputSchema"])
                let properties = try #require(schema["properties"])
                let category = try #require(properties["category"])
                #expect(category["enum"] == nil, "category 목록은 junk-categories.json에서 온다")
                let withEnum = category.setting("enum", .array(categoryIDs.map { .string($0) }))
                expected = expected.setting("inputSchema", schema.setting("properties", properties.setting("category", withEnum)))
            }
            #expect(swiftTool == expected, "\(name)이 약속과 다릅니다. Swift 쪽:\n\(swiftTool.pretty)")
            // 키 순서도 같게(모델이 읽는 모양이 같도록)
            #expect(swiftTool.objectKeys.sorted() == expected.objectKeys.sorted())
            #expect(swiftTool["inputSchema"]?["properties"]?.objectKeys == expected["inputSchema"]?["properties"]?.objectKeys,
                    "\(name) 인자 순서")
        }
        #expect(Set(macos["toolDescriptions"]?.objectKeys ?? []) == Set(ToolDefinitions.allNames))
        #expect(ToolDefinitions.readOnlyNames == Self.strings(mcp["toolGroups"]?["readOnly"]))
        #expect(ToolDefinitions.removalNames == Self.strings(mcp["toolGroups"]?["removal"]))
    }

    @Test func 서버가_내보내는_값이_약속과_같다() throws {
        let mcp = try Self.load("mcp.json")
        let macos = try Self.load("platforms/macos.json")
        #expect(ToolDefinitions.instructions == macos["instructions"]?.stringValue)

        let h = try FakeHome()
        let result = try #require(try h.initialize()["result"])
        #expect(result["instructions"] == macos["instructions"])
        #expect(result["serverInfo"]?["name"] == mcp["server"]?["name"])
        #expect(result["serverInfo"]?["title"] == mcp["server"]?["title"])
        #expect(try h.request("tools/list")["result"]?["tools"] == .array(ToolDefinitions.all()))

        #expect(MCPServer.modernVersions == Self.strings(mcp["protocolVersions"]?["modern"]))
        #expect(MCPServer.legacyVersions == Self.strings(mcp["protocolVersions"]?["legacy"]))

        let env = h.server.tools.env
        let limits = try #require(mcp["limits"])
        #expect(env.scanLifetime == limits["scanLifetimeSeconds"]?.numberValue)
        #expect(env.tokenLifetime == limits["tokenLifetimeSeconds"]?.numberValue)
        #expect(env.confirmationTimeout == limits["confirmationTimeoutSeconds"]?.numberValue)
        #expect(env.cancelCooldown == limits["cancelCooldownSeconds"]?.numberValue)
    }

    // MARK: 분류 · 등급

    @Test func 정크_분류가_약속과_같다() throws {
        let all = try #require(try Self.load("junk-categories.json")["categories"]?.arrayValue)
        let ids = all.compactMap { $0["id"]?.stringValue }
        #expect(Set(ids).count == ids.count, "분류 id가 겹칩니다")

        let shared = try Self.macCategories()
        #expect(shared.compactMap { $0["id"]?.stringValue } == JunkCategory.allCases.map(\.rawValue))
        for category in JunkCategory.allCases {
            let entry = try #require(shared.first { $0["id"]?.stringValue == category.rawValue }, "\(category.rawValue) 없음")
            #expect(entry["title"]?.stringValue == category.title, "\(category.rawValue) 이름")
            #expect(entry["description"]?.stringValue == category.summary, "\(category.rawValue) 설명")
        }
    }

    @Test func 안전_등급이_약속과_같다() throws {
        let grades = try #require(try Self.load("safety-grades.json")["grades"]?.arrayValue)
        let all: [Safety] = [.safe, .caution, .infoOnly]
        #expect(grades.compactMap { $0["id"]?.stringValue } == all.map(ToolKit.grade))
        for safety in all {
            let entry = try #require(grades.first { $0["id"]?.stringValue == ToolKit.grade(safety) })
            #expect(entry["title"]?.stringValue == safety.title, "\(safety)")
            // 분류별 예외가 없는 보통 항목으로 등급 규칙을 본다
            let item = JunkItem(id: "x", category: .userCaches, name: "x", displayPath: "~/x", safety: safety, note: nil,
                                size: 1, fileCount: 1, targets: ["/x"])
            #expect(entry["selectedByDefault"]?.boolValue == item.isSelectedByDefault, "\(safety)")
            #expect(entry["removable"]?.boolValue == item.isRemovable, "\(safety)")
        }
    }

    /// MCP 결과(scan_junk · clean_junk)가 등급 · 분류 약속대로 나오는지. Windows도 같은 결과를 내야 한다.
    @Test func 스캔_결과의_등급_규칙이_약속과_같다() throws {
        let grades = try #require(try Self.load("safety-grades.json")["grades"]?.arrayValue)
        let categories = try Self.macCategories()
        let h = try FakeHome()
        _ = try h.initialize()
        let scan = try h.scanJunk()
        let items = try #require(scan["items"]?.arrayValue)
        var seen: Set<String> = []
        for item in items where item["category"]?.stringValue != JunkCategory.simulatorRuntimes.rawValue {
            let gradeID = try #require(item["grade"]?.stringValue)
            let grade = try #require(grades.first { $0["id"]?.stringValue == gradeID }, "약속에 없는 등급 \(gradeID)")
            let name = item["name"]?.stringValue ?? ""
            #expect(item["selected_by_default"] == grade["selectedByDefault"], "\(name)")
            #expect(item["removable"] == grade["removable"], "\(name)")
            let category = categories.first { $0["id"] == item["category"] }
            #expect(item["category_title"] == category?["title"], "\(name)")

            guard grade["removable"] == true, !seen.contains(gradeID) else { continue }
            seen.insert(gradeID)
            // allow_caution 없이 미리보기를 청하면 주의 등급만 거절된다(미리보기는 아무것도 지우지 않는다)
            let args: JSONValue = ["scan_id": scan["scan_id"]!, "item_ids": h.ids([item["id"]!.stringValue!])]
            let result = try h.call("clean_junk", args)
            let refused = result["isError"] == true
                && (result["content"]?.arrayValue?.first?["text"]?.stringValue?.contains("allow_caution: true") == true)
            #expect(.bool(refused) == grade["requiresAllowCaution"], "\(name): \(result.serialized)")
        }
        #expect(seen == ["safe", "caution"], "가짜 홈에 안전 · 주의 항목이 있어야 합니다")
        #expect(h.confirmer.requests.isEmpty)
        h.expectOutsideUntouched()
    }
}
