import Foundation
import SweeplyCore

/// 확인 창에 보여 줄 내용
public struct ConfirmationRequest: Sendable, Equatable {
    /// 요청한 AI 앱 이름(앱이 스스로 밝힌 이름)
    public var clientName: String
    /// 예: "정크 정리"
    public var actionTitle: String
    /// 실행 단추 글(예: "지우기", "휴지통으로 옮기기")
    public var confirmLabel: String
    /// 되돌릴 수 없게 바로 지우는지(아니면 휴지통으로 옮긴다)
    public var permanent: Bool
    /// 한 줄씩: "이름 · 용량"
    public var lines: [String]
    public var itemCount: Int
    public var totalBytes: Int64
    /// 합계에 simctl 런타임 크기(최대치)가 들어 있으면 "최대"를 붙인다
    public var totalIsUpperBound = false
    /// 주의 항목 경고(한 줄씩)
    public var warnings: [String]
    public var timeout: TimeInterval

    public init(clientName: String, actionTitle: String, confirmLabel: String, permanent: Bool, lines: [String],
                itemCount: Int, totalBytes: Int64, warnings: [String], timeout: TimeInterval) {
        self.clientName = clientName
        self.actionTitle = actionTitle
        self.confirmLabel = confirmLabel
        self.permanent = permanent
        self.lines = lines
        self.itemCount = itemCount
        self.totalBytes = totalBytes
        self.warnings = warnings
        self.timeout = timeout
    }

    /// 확인 창 본문(한국어)
    public var message: String {
        var text = "「\(clientName)」에서 \(AppIdentity.displayName)로 다음을 \(permanent ? "지우려고" : "휴지통으로 옮기려고") 합니다.\n\n"
        text += "\(actionTitle) · \(itemCount)개 · \(totalIsUpperBound ? "최대 " : "")\(formatBytesShort(totalBytes))"
        text += permanent ? " (바로 삭제 — 되돌릴 수 없음)" : " (휴지통으로 이동 — 되돌릴 수 있음)"
        text += "\n"
        let shown = lines.prefix(8)
        for line in shown { text += "\n• \(line)" }
        if lines.count > shown.count { text += "\n• … 외 \(lines.count - shown.count)개" }
        if !warnings.isEmpty {
            text += "\n"
            for warning in warnings.prefix(5) { text += "\n⚠️ \(warning)" }
            if warnings.count > 5 { text += "\n⚠️ … 외 \(warnings.count - 5)개" }
        }
        text += "\n\n직접 요청한 일이 아니면 취소를 누르세요. \(Int(timeout))초 안에 누르지 않으면 취소됩니다."
        return text
    }
}

public enum ConfirmationOutcome: Sendable, Equatable {
    case approved
    case cancelled
    case timedOut
    /// 확인 창을 띄울 수 없다(화면이 없는 세션 등)
    case unavailable(String)
}

/// 지우기 직전에 사람에게 묻는다. 실제는 macOS 확인 창(`DialogConfirmer`), 시험은 가짜를 넣는다.
public protocol Confirmer: Sendable {
    func confirm(_ request: ConfirmationRequest) -> ConfirmationOutcome
}

/// macOS 확인 창. `osascript`의 `display dialog`로 이 프로세스가 직접 띄운다(다른 앱을 조종하지 않으므로 자동화 권한이 필요 없다).
///
/// - 기본 단추와 Esc · Return은 "취소"다.
/// - `timeout`초 안에 누르지 않으면 취소로 본다.
/// - 로그인한 화면 세션(Aqua)이 아니거나 화면 주인이 이 사용자가 아니면 띄우지 않고 거부한다.
public struct DialogConfirmer: Confirmer {
    public init() {}

    static let script = """
    on run argv
        set theMessage to item 1 of argv
        set theTitle to item 2 of argv
        set okLabel to item 3 of argv
        set cancelLabel to item 4 of argv
        set waitSeconds to (item 5 of argv) as integer
        activate
        try
            set answer to display dialog theMessage with title theTitle buttons {cancelLabel, okLabel} default button cancelLabel cancel button cancelLabel with icon caution giving up after waitSeconds
        on error number -128
            return "cancel"
        end try
        if gave up of answer then return "timeout"
        if button returned of answer is okLabel then return "approve"
        return "cancel"
    end run
    """

    public func confirm(_ request: ConfirmationRequest) -> ConfirmationOutcome {
        if let reason = GUISession.unavailableReason() { return .unavailable(reason) }
        let seconds = max(1, Int(request.timeout.rounded()))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", DialogConfirmer.script, request.message, "\(AppIdentity.displayName) · AI 요청 확인",
                             request.confirmLabel, "취소", String(seconds)]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return .unavailable("확인 창을 띄우지 못함: \(error.localizedDescription)") }
        // 창이 스스로 닫히지 않는 경우에 대비해 넉넉히 기다린 뒤 멈춘다(취소로 본다)
        if done.wait(timeout: .now() + .seconds(seconds + 15)) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + .seconds(3))
            return .timedOut
        }
        let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard process.terminationStatus == 0 else { return .unavailable("확인 창을 띄우지 못함(osascript \(process.terminationStatus))") }
        switch text {
        case "approve": return .approved
        case "timeout": return .timedOut
        default: return .cancelled
        }
    }
}

/// 화면이 있는 로그인 세션인지
public enum GUISession {
    /// 확인 창을 띄울 수 있으면 nil, 아니면 까닭
    public static func unavailableReason() -> String? {
        // launchd 세션 종류: 화면 로그인 세션이면 "Aqua"(SSH · 백그라운드는 다르다)
        let manager = run("/bin/launchctl", ["managername"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard manager == "Aqua" else { return "화면이 있는 로그인 세션이 아님(\(manager ?? "알 수 없음"))" }
        // 화면 앞의 사용자가 이 사용자인지
        var st = stat()
        guard stat("/dev/console", &st) == 0, st.st_uid == getuid() else { return "화면 앞의 사용자가 이 사용자가 아님" }
        return nil
    }

    static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}

/// 항상 같은 답을 하는 확인자(시험 · 디버그 빌드용)
public struct FixedConfirmer: Confirmer {
    public let outcome: ConfirmationOutcome
    public init(_ outcome: ConfirmationOutcome) { self.outcome = outcome }
    public func confirm(_ request: ConfirmationRequest) -> ConfirmationOutcome { outcome }
}

/// 사람이 읽는 용량(10진 단위, Finder와 같다). 로캘과 상관없이 늘 같은 모양: "1.23 GB"
public func formatBytesShort(_ bytes: Int64) -> String {
    let units = ["bytes", "KB", "MB", "GB", "TB", "PB"]
    var value = Double(max(0, bytes))
    var index = 0
    while value >= 1000, index < units.count - 1 {
        value /= 1000
        index += 1
    }
    if index == 0 { return "\(Int64(value)) bytes" }
    let digits = value >= 100 ? 0 : (value >= 10 ? 1 : 2)
    var number = String(format: "%.\(digits)f", value)
    if number.contains(".") {
        while number.hasSuffix("0") { number.removeLast() }
        if number.hasSuffix(".") { number.removeLast() }
    }
    return "\(number) \(units[index])"
}
