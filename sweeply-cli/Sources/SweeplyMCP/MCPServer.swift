import Foundation

/// MCP 서버(JSON-RPC 2.0). 전송과 상관없이 메시지 하나를 받아 답 하나(또는 없음)를 만든다.
///
/// 두 세대의 규격을 함께 받는다(규격의 "dual-era"):
/// - 지금 규격(2026-07-28): 요청마다 `_meta`에 `io.modelcontextprotocol/protocolVersion` 등을 싣고, `initialize`가 없다.
///   `server/discover`로 지원 버전을 알린다.
/// - 이전 규격(2025-11-25 이하): `initialize`로 버전을 맞추고 `notifications/initialized`, `ping`을 쓴다.
public final class MCPServer: @unchecked Sendable {
    /// 지금 규격(요청마다 버전을 싣는 방식)
    public static let modernVersions = ["2026-07-28"]
    /// 이전 규격(`initialize`로 맞추는 방식). 앞이 최신.
    public static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    public static var supportedVersions: [String] { modernVersions + legacyVersions }

    static let metaVersion = "io.modelcontextprotocol/protocolVersion"
    static let metaClientInfo = "io.modelcontextprotocol/clientInfo"
    static let metaClientCapabilities = "io.modelcontextprotocol/clientCapabilities"
    static let metaServerInfo = "io.modelcontextprotocol/serverInfo"

    /// JSON-RPC 오류 코드
    public enum ErrorCode {
        public static let parseError: Int64 = -32700
        public static let invalidRequest: Int64 = -32600
        public static let methodNotFound: Int64 = -32601
        public static let invalidParams: Int64 = -32602
        public static let internalError: Int64 = -32603
        public static let unsupportedProtocolVersion: Int64 = -32022
    }

    let tools: ToolKit
    private let lock = NSLock()
    private var legacyVersion: String?
    private var legacyClientName: String?
    /// 오류를 적을 곳(표준 오류). stdout에는 프로토콜 메시지만 쓴다.
    public var log: @Sendable (String) -> Void = { _ in }

    public init(environment: MCPEnvironment) {
        tools = ToolKit(environment: environment)
    }

    /// 이전 규격으로 맞춘 버전(아직 `initialize`를 받지 않았으면 nil)
    public var negotiatedLegacyVersion: String? {
        lock.lock(); defer { lock.unlock() }
        return legacyVersion
    }

    // MARK: - 메시지 처리

    /// 들어온 메시지 하나의 정체
    public enum Incoming {
        /// 답할 요청
        case request(id: JSONValue, method: String, params: JSONValue?)
        /// 답하지 않는 알림
        case notification(method: String, params: JSONValue?)
        /// 곧바로 돌려줄 오류(잘못된 JSON · 요청 형식)
        case invalid(JSONValue)
        /// 무시할 것(클라이언트가 보낸 응답 등)
        case ignore
    }

    /// 한 줄을 읽어 요청 · 알림으로 나눈다.
    public func classify(_ line: String) -> Incoming {
        let message: JSONValue
        do { message = try JSONValue.parse(line) } catch {
            return .invalid(MCPServer.errorResponse(id: .null, code: ErrorCode.parseError, message: "Parse error: not valid JSON"))
        }
        if case .array = message {
            return .invalid(MCPServer.errorResponse(id: .null, code: ErrorCode.invalidRequest, message: "Invalid Request: JSON-RPC batches are not supported"))
        }
        guard message.isObject else {
            return .invalid(MCPServer.errorResponse(id: .null, code: ErrorCode.invalidRequest, message: "Invalid Request: expected a JSON object"))
        }
        let id = message["id"]
        let idIsValid: Bool = {
            switch id {
            case .string?, .int?: return true
            case .double(let d)? where d.rounded() == d: return true
            default: return false
            }
        }()
        guard let method = message["method"]?.stringValue else {
            // 응답(result · error)이면 무시한다. 이 서버는 요청을 보내지 않는다.
            if message["result"] != nil || message["error"] != nil { return .ignore }
            return .invalid(MCPServer.errorResponse(id: idIsValid ? id! : .null, code: ErrorCode.invalidRequest, message: "Invalid Request: missing method"))
        }
        let params = message["params"]
        guard message["jsonrpc"]?.stringValue == "2.0" else {
            if id == nil { return .ignore }
            return .invalid(MCPServer.errorResponse(id: idIsValid ? id! : .null, code: ErrorCode.invalidRequest, message: "Invalid Request: jsonrpc must be \"2.0\""))
        }
        guard let id else { return .notification(method: method, params: params) }
        guard idIsValid else {
            return .invalid(MCPServer.errorResponse(id: .null, code: ErrorCode.invalidRequest, message: "Invalid Request: id must be a string or an integer"))
        }
        return .request(id: id, method: method, params: params)
    }

    /// 알림 처리. 답하지 않는다.
    public func handleNotification(method: String, params: JSONValue?) {
        switch method {
        case "notifications/initialized", "notifications/cancelled", "notifications/progress",
             "notifications/roots/list_changed":
            break
        default:
            log("모르는 알림(무시): \(method)")
        }
    }

    /// 요청 처리. 답(결과 또는 오류) 메시지를 돌려준다.
    public func handleRequest(id: JSONValue, method: String, params: JSONValue?,
                              progress: @escaping (Double, Double?, String) -> Void = { _, _, _ in },
                              isCancelled: @escaping @Sendable () -> Bool = { false }) -> JSONValue {
        if let params, !params.isObject, params != .null {
            return MCPServer.errorResponse(id: id, code: ErrorCode.invalidParams, message: "Invalid params: params must be an object")
        }
        let meta = params?["_meta"]
        if method == "initialize" { return initialize(id: id, params: params) }

        // 지금 규격: 요청마다 버전과 클라이언트 능력을 싣는다
        if let versionValue = meta?[MCPServer.metaVersion] {
            guard let version = versionValue.stringValue else {
                return MCPServer.errorResponse(id: id, code: ErrorCode.invalidParams, message: "Invalid params: _meta \(MCPServer.metaVersion) must be a string")
            }
            guard MCPServer.modernVersions.contains(version) else {
                return MCPServer.errorResponse(id: id, code: ErrorCode.unsupportedProtocolVersion, message: "Unsupported protocol version",
                                               data: ["supported": .array(MCPServer.supportedVersions.map { .string($0) }), "requested": .string(version)])
            }
            guard meta?[MCPServer.metaClientCapabilities]?.isObject == true else {
                return MCPServer.errorResponse(id: id, code: ErrorCode.invalidParams, message: "Invalid params: missing required _meta \(MCPServer.metaClientCapabilities)")
            }
            let clientInfo = meta?[MCPServer.metaClientInfo]
            let clientName = clientInfo?["title"]?.stringValue ?? clientInfo?["name"]?.stringValue
            return dispatch(id: id, method: method, params: params, modern: true, clientName: clientName,
                            progress: progress, isCancelled: isCancelled)
        }

        // 이전 규격
        if method == "ping" { return MCPServer.resultResponse(id: id, result: [:]) }
        lock.lock()
        let initialized = legacyVersion != nil
        let clientName = legacyClientName
        lock.unlock()
        guard initialized else {
            return MCPServer.errorResponse(
                id: id, code: ErrorCode.invalidParams,
                message: "Invalid params: missing _meta \(MCPServer.metaVersion). Send initialize first, or include per-request _meta (protocol \(MCPServer.modernVersions[0])).",
                data: ["supported": .array(MCPServer.supportedVersions.map { .string($0) })])
        }
        return dispatch(id: id, method: method, params: params, modern: false, clientName: clientName,
                        progress: progress, isCancelled: isCancelled)
    }

    /// 한 줄 받아 한 줄 돌려준다(알림 · 무시할 메시지는 nil). 시험과 간단한 실행용.
    public func handleLine(_ line: String) -> String? {
        switch classify(line) {
        case .invalid(let response): return response.serialized
        case .ignore: return nil
        case .notification(let method, let params):
            handleNotification(method: method, params: params)
            return nil
        case .request(let id, let method, let params):
            return handleRequest(id: id, method: method, params: params).serialized
        }
    }

    // MARK: - 메서드

    private func initialize(id: JSONValue, params: JSONValue?) -> JSONValue {
        guard let requested = params?["protocolVersion"]?.stringValue else {
            return MCPServer.errorResponse(id: id, code: ErrorCode.invalidParams, message: "Invalid params: protocolVersion is required",
                                           data: ["supported": .array(MCPServer.legacyVersions.map { .string($0) })])
        }
        // 요청한 버전을 지원하면 그대로, 아니면 지원하는 최신 이전 규격 버전으로 답한다
        let version = MCPServer.legacyVersions.contains(requested) ? requested : MCPServer.legacyVersions[0]
        let clientInfo = params?["clientInfo"]
        let clientName = clientInfo?["title"]?.stringValue ?? clientInfo?["name"]?.stringValue
        lock.lock()
        legacyVersion = version
        legacyClientName = clientName
        lock.unlock()
        log("initialize: \(ToolKit.displayName(clientName)) · 버전 \(version)(요청 \(requested))")
        return MCPServer.resultResponse(id: id, result: [
            "protocolVersion": .string(version),
            "capabilities": ["tools": [:]],
            "serverInfo": MCPServer.serverInfo,
            "instructions": .string(ToolDefinitions.instructions),
        ])
    }

    static let serverInfo: JSONValue = [
        "name": .string(ServerInfo.name),
        "title": .string(ServerInfo.title),
        "version": .string(ServerInfo.version),
    ]

    private func dispatch(id: JSONValue, method: String, params: JSONValue?, modern: Bool, clientName: String?,
                          progress: @escaping (Double, Double?, String) -> Void,
                          isCancelled: @escaping @Sendable () -> Bool) -> JSONValue {
        func ok(_ result: JSONValue) -> JSONValue {
            guard modern else { return MCPServer.resultResponse(id: id, result: result) }
            // 지금 규격: 모든 결과에 resultType, 서버 정보는 _meta에
            var out = JSONValue.object([("resultType", "complete")])
            if case .object(let pairs) = result { for (k, v) in pairs { out = out.setting(k, v) } }
            out = out.setting("_meta", [MCPServer.metaServerInfo: MCPServer.serverInfo])
            return MCPServer.resultResponse(id: id, result: out)
        }

        switch method {
        case "ping":
            return ok([:])
        case "server/discover":
            return ok([
                "supportedVersions": .array(MCPServer.supportedVersions.map { .string($0) }),
                "capabilities": ["tools": [:]],
                "instructions": .string(ToolDefinitions.instructions),
                "ttlMs": 3_600_000,
                "cacheScope": "public",
            ])
        case "tools/list":
            if let cursor = params?["cursor"], cursor != .null {
                return MCPServer.errorResponse(id: id, code: ErrorCode.invalidParams, message: "Invalid params: unknown cursor")
            }
            var result: JSONValue = ["tools": .array(ToolDefinitions.all())]
            if modern {
                result = result.setting("ttlMs", 3_600_000).setting("cacheScope", "public")
            }
            return ok(result)
        case "tools/call":
            guard let name = params?["name"]?.stringValue else {
                return MCPServer.errorResponse(id: id, code: ErrorCode.invalidParams, message: "Invalid params: name is required")
            }
            let arguments = params?["arguments"]
            if let arguments, arguments != .null, !arguments.isObject {
                return MCPServer.errorResponse(id: id, code: ErrorCode.invalidParams, message: "Invalid params: arguments must be an object")
            }
            guard ToolDefinitions.allNames.contains(name) else {
                return MCPServer.errorResponse(id: id, code: ErrorCode.invalidParams, message: "Unknown tool: \(name)")
            }
            let context = CallContext(clientName: clientName, progress: progress, isCancelled: isCancelled)
            let output = tools.call(name, arguments: arguments, context: context)
            return ok(MCPServer.toolResult(output))
        default:
            return MCPServer.errorResponse(id: id, code: ErrorCode.methodNotFound, message: "Method not found: \(method)")
        }
    }

    /// 도구 결과: 구조화 결과(structuredContent)와, 그것을 직렬화한 글(content). 오류는 글만.
    static func toolResult(_ output: ToolOutput) -> JSONValue {
        if output.isError, let message = output.structured["error"]?.stringValue {
            return ["content": [["type": "text", "text": .string(message)]], "isError": true]
        }
        return [
            "content": [["type": "text", "text": .string(output.structured.serialized)]],
            "structuredContent": output.structured,
            "isError": .bool(output.isError),
        ]
    }

    // MARK: - 메시지 모양

    public static func resultResponse(id: JSONValue, result: JSONValue) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    public static func errorResponse(id: JSONValue, code: Int64, message: String, data: JSONValue? = nil) -> JSONValue {
        var error: JSONValue = ["code": .int(code), "message": .string(message)]
        if let data { error = error.setting("data", data) }
        return ["jsonrpc": "2.0", "id": id, "error": error]
    }
}
