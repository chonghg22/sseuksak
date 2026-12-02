import Foundation
import SweeplyCore

/// stdio 전송: 표준 입력에서 한 줄에 메시지 하나를 읽고, 표준 출력에 한 줄에 메시지 하나를 쓴다.
/// 표준 출력에는 프로토콜 메시지만 쓴다. 기록은 표준 오류로.
///
/// - 도구 호출(`tools/call`)은 한 줄로 선 일꾼에서 차례로 돈다(지우는 일이 겹치지 않게).
///   그동안에도 `ping` · `tools/list` 같은 가벼운 요청과 취소 알림은 바로 처리한다.
/// - `notifications/cancelled`를 받으면 그 요청의 스캔을 멈추고 답하지 않는다. 확인 창이 떠 있었다면 눌러도 지우지 않는다.
/// - 표준 입력이 닫히면 이미 받은 요청까지 마치고 나간다.
public final class StdioTransport: @unchecked Sendable {
    let server: MCPServer
    private let writeLock = NSLock()
    private let flagsLock = NSLock()
    private var flags: [String: CancelFlag] = [:]
    private let worker = DispatchQueue(label: "\(AppIdentity.mcpHelperName).tools")

    public init(server: MCPServer) {
        self.server = server
    }

    final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func cancel() { lock.lock(); value = true; lock.unlock() }
    }

    public static func logToStandardError(_ text: String) {
        FileHandle.standardError.write(Data("[\(AppIdentity.mcpHelperName)] \(text)\n".utf8))
    }

    /// 표준 입력이 닫힐 때까지 돈다.
    public func run() {
        signal(SIGPIPE, SIG_IGN)
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            receive(trimmed)
        }
        // 입력이 닫혔다: 이미 받은 요청까지 마치고 나간다(답은 출력이 열려 있으면 간다)
        worker.sync {}
    }

    func receive(_ line: String) {
        switch server.classify(line) {
        case .ignore:
            break
        case .invalid(let response):
            write(response)
        case .notification(let method, let params):
            if method == "notifications/cancelled", let requestID = params?["requestId"] {
                flagsLock.lock()
                flags[requestID.serialized]?.cancel()
                flagsLock.unlock()
                server.log("취소 요청: \(requestID.serialized)")
            }
            server.handleNotification(method: method, params: params)
        case .request(let id, let method, let params):
            guard method == "tools/call" else {
                write(server.handleRequest(id: id, method: method, params: params))
                return
            }
            let flag = CancelFlag()
            let key = id.serialized
            flagsLock.lock()
            flags[key] = flag
            flagsLock.unlock()
            let progress = makeProgress(token: params?["_meta"]?["progressToken"], flag: flag)
            worker.async { [self] in
                let response = flag.isCancelled
                    ? nil
                    : server.handleRequest(id: id, method: method, params: params, progress: progress,
                                           isCancelled: { flag.isCancelled })
                flagsLock.lock()
                flags[key] = nil
                flagsLock.unlock()
                // 취소된 요청에는 더 보내지 않는다
                if let response, !flag.isCancelled { write(response) }
            }
        }
    }

    /// 진행 알림을 보내는 함수. 진행 토큰이 없으면 아무것도 하지 않는다. 값은 늘어나기만 하고, 0.5초에 한 번까지.
    func makeProgress(token: JSONValue?, flag: CancelFlag) -> (Double, Double?, String) -> Void {
        guard let token, token != .null else { return { _, _, _ in } }
        let state = ProgressState()
        return { [weak self] value, total, message in
            guard let self, !flag.isCancelled, state.shouldSend(value) else { return }
            var params: JSONValue = ["progressToken": token, "progress": .double(value)]
            if let total { params = params.setting("total", .double(total)) }
            if !message.isEmpty { params = params.setting("message", .string(message)) }
            self.write(["jsonrpc": "2.0", "method": "notifications/progress", "params": params])
        }
    }

    final class ProgressState: @unchecked Sendable {
        private let lock = NSLock()
        private var last: Double = -1
        private var lastSent = Date.distantPast
        func shouldSend(_ value: Double) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard value > last, Date().timeIntervalSince(lastSent) >= 0.5 else { return false }
            last = value
            lastSent = Date()
            return true
        }
    }

    func write(_ message: JSONValue) {
        let data = Array((message.serialized + "\n").utf8)
        writeLock.lock()
        defer { writeLock.unlock() }
        var offset = 0
        while offset < data.count {
            let n = data[offset...].withUnsafeBytes { Darwin.write(STDOUT_FILENO, $0.baseAddress, $0.count) }
            if n > 0 { offset += n } else if n < 0, errno == EINTR { continue } else { return }
        }
    }
}
