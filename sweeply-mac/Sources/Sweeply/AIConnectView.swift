import AppKit
import Observation
import SweeplyConnect
import SweeplyCore
import SwiftUI

private typealias P = Theme.Palette
private typealias F = Theme.Font

/// AI 연결(MCP) 화면의 상태. 설정을 읽는 일은 화면을 열 때 · 새로 고칠 때, 쓰는 일은 버튼을 눌렀을 때만 한다.
@MainActor
@Observable
final class AIConnectModel {
    /// 앱과 같은 폴더의 도우미(번들이면 Contents/MacOS, 개발 빌드면 같은 빌드 폴더)
    let helperURL = (Bundle.main.executableURL ?? Bundle.main.bundleURL).deletingLastPathComponent()
        .appendingPathComponent(MCPConnector.helperName)

    /// 가짜 홈으로 띄웠으면 모든 설정 · 링크 · claude 찾기를 그 안에서만 한다
    let isFakeHome = LaunchOptions.fakeHome != nil

    let connector: MCPConnector

    var helperExists = false
    var linkState: HelperLink.State = .missing
    var statuses: [AIClient: MCPConnector.Status] = [:]
    /// 작업 중인 앱
    var busy: AIClient?
    /// 앱마다 마지막으로 한 일(한 줄)
    var results: [AIClient: MCPConnector.Outcome] = [:]
    /// 덮어쓰기 전에 묻는 중
    var conflict: Conflict?
    /// 다시 켜야 적용되는 앱
    var needsRestart: Set<AIClient> = []
    var restarting = false
    /// 방금 복사한 설정(잠깐 "복사됨"을 보여 준다)
    var copiedKey: String?

    struct Conflict: Identifiable {
        let client: AIClient
        let current: String
        var id: String { client.id }
    }

    init() {
        let home = Services.locations.home
        let fake = LaunchOptions.fakeHome != nil
        connector = MCPConnector(
            home: home, helperPath: helperURL.path,
            isAppInstalled: { client in
                guard let id = client.bundleIdentifier else { return false }
                if fake {
                    // 가짜 홈: 그 안의 Applications만 본다
                    let name = client == .claudeDesktop ? "Claude.app" : "Cursor.app"
                    return FileManager.default.fileExists(atPath: home.appendingPathComponent("Applications/\(name)").path)
                }
                return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
            },
            // 가짜 홈이면 이 맥의 실제 claude(Homebrew 등)를 부르지 않는다
            claudeCandidates: fake ? ClaudeCodeCLI.defaultCandidates(home: home).filter { $0.hasPrefix(home.path + "/") } : nil)
    }

    var home: URL { connector.home }
    var linkDisplay: String { "~/.local/bin/\(MCPConnector.helperName)" }

    /// 설정을 다시 읽는다(읽기만)
    func refresh() {
        helperExists = FileManager.default.isExecutableFile(atPath: helperURL.path)
        linkState = connector.link.state
        let connector = connector
        Task {
            // ~/.claude.json은 클 수 있어 화면 밖에서 읽는다
            let fresh = await Task.detached(priority: .userInitiated) {
                Dictionary(uniqueKeysWithValues: AIClient.allCases.map { ($0, connector.status($0)) })
            }.value
            withMotion(Theme.Motion.snappy) { statuses = fresh }
        }
    }

    func connect(_ client: AIClient, replaceOther: Bool = false) {
        run(client) { $0.connect(client, replaceOther: replaceOther) }
    }

    func disconnect(_ client: AIClient) {
        run(client) { $0.disconnect(client) }
    }

    private func run(_ client: AIClient, _ work: @escaping @Sendable (MCPConnector) -> MCPConnector.Outcome) {
        guard busy == nil else { return }
        busy = client
        let connector = connector
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { work(connector) }.value
            withMotion(Theme.Motion.snappy) {
                busy = nil
                if let current = outcome.conflict {
                    conflict = Conflict(client: client, current: current)
                } else {
                    results[client] = outcome
                    if outcome.needsRestart { needsRestart.insert(client) } else if outcome.ok { needsRestart.remove(client) }
                }
            }
            refresh()
        }
    }

    /// Claude Desktop을 정상 종료한 뒤 다시 켠다(사용자가 '다시 켜기'를 눌렀을 때만).
    func restartClaude() {
        let client = AIClient.claudeDesktop
        guard !restarting else { return }
        guard !isFakeHome else {
            results[client] = MCPConnector.Outcome(ok: true, message: "가짜 홈으로 띄워서 실제 Claude는 다시 켜지 않았어요",
                                                   conflict: nil, needsRestart: false)
            needsRestart.remove(client)
            return
        }
        guard let id = client.bundleIdentifier else { return }
        restarting = true
        Task {
            defer { restarting = false }
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            let appURL = running.first?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            // 강제 종료하지 않는다. 앱이 종료를 미루면(저장 확인 등) 기다리다 알린다.
            for app in running { app.terminate() }
            for _ in 0..<80 where !running.allSatisfy(\.isTerminated) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard running.allSatisfy(\.isTerminated) else {
                results[client] = MCPConnector.Outcome(ok: false, message: "Claude가 아직 종료되지 않았어요. Claude 창을 확인하고 직접 다시 켜 주세요",
                                                       conflict: nil, needsRestart: false)
                return
            }
            guard let appURL else {
                results[client] = MCPConnector.Outcome(ok: false, message: "Claude 앱을 찾지 못했어요", conflict: nil, needsRestart: false)
                return
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            do {
                _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
                withMotion(Theme.Motion.snappy) {
                    needsRestart.remove(client)
                    results[client] = MCPConnector.Outcome(ok: true, message: "Claude를 다시 켰어요", conflict: nil, needsRestart: false)
                }
            } catch {
                results[client] = MCPConnector.Outcome(ok: false, message: "Claude를 켜지 못했어요: \(error.localizedDescription)",
                                                       conflict: nil, needsRestart: false)
            }
        }
    }

    func copy(_ text: String, key: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withMotion(Theme.Motion.snappy) { copiedKey = key }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if copiedKey == key { withMotion(Theme.Motion.snappy) { copiedKey = nil } }
        }
    }

    // MARK: 직접 설정하기(복사용)

    /// 설정에 넣을 명령: 링크가 이 앱을 가리키면 링크(한글 · 공백 없는 경로), 아니면 앱 안의 도우미
    var commandPath: String { linkState == .ours ? connector.link.linkURL.path : helperURL.path }

    func snippet(_ client: AIClient) -> String {
        switch client {
        case .claudeCode:
            return "claude mcp add --scope user \(MCPConnector.serverName) -- \(shellQuoted(commandPath))"
        case .claudeDesktop, .cursor:
            let entry = connector.entry(client, command: commandPath)
            let root = OrderedJSON.object([("mcpServers", .object([(MCPConnector.serverName, entry)]))])
            return root.pretty.trimmingCharacters(in: .newlines)
        }
    }

    var otherSnippet: String {
        connector.entry(.cursor, command: commandPath).pretty.trimmingCharacters(in: .newlines)
    }

    private func shellQuoted(_ s: String) -> String {
        let safe = s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "/._-~".unicodeScalars.contains($0) }
        return safe ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 홈 폴더를 `~`로 줄인 경로
    func tilde(_ path: String) -> String {
        path.hasPrefix(home.path + "/") ? "~" + path.dropFirst(home.path.count) : path
    }
}

// MARK: - 화면

/// AI 연결: 앱마다 상태를 보여 주고, 버튼 한 번으로 연결 · 해제한다
struct AIConnectView: View {
    @Environment(AIConnectModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: "AI 연결", subtitle: "Claude · Cursor 같은 AI 앱이 \(AppIdentity.displayName)로 살펴보고, 확인한 것만 정리해요") {
                Button { model.refresh() } label: { Label("새로 고침", systemImage: "arrow.clockwise") }
                    .buttonStyle(GhostButtonStyle())
                    .disabled(model.busy != nil)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    IntroCard()
                    if !model.helperExists {
                        NoticeCard(tone: .warning, symbol: "exclamationmark", title: "이 빌드에는 MCP 도우미가 없어요",
                                   message: "\(AppIdentity.displayName).app으로 설치한 뒤 연결할 수 있어요.")
                    }
                    SectionLabel(text: "앱별 연결")
                    ForEach(AIClient.allCases) { client in
                        ClientCard(client: client)
                    }
                    OtherAppsCard()
                    NoticeCard(tone: .info, symbol: "lock.shield",
                               title: "지우기는 늘 이 맥에서 직접 눌러야 해요",
                               message: "AI는 경로를 넘길 수 없고, 스캔한 목록의 항목만 고를 수 있어요. 미리보기를 보여 준 뒤 이 맥 화면에 확인 창이 뜨고, 거기서 누르지 않으면 아무것도 지우지 않아요. 도우미는 AI 앱이 띄우므로 그 앱의 폴더 접근 권한을 따라요(휴지통 · Safari 캐시까지 보려면 AI 앱에 전체 디스크 접근 권한).")
                }
                .padding(.bottom, 8)
            }
            .darkScroll()
            .fadeBottomEdge()
        }
        .mainContainer(maxWidth: 1000)
        .onAppear { model.refresh() }
        .alert(item: $model.conflict) { conflict in
            Alert(
                title: Text("\(conflict.client.name)에 이미 다른 \(MCPConnector.serverName) 항목이 있어요"),
                message: Text("지금은 ‘\(conflict.current)’을(를) 가리켜요. 바꾸면 이 항목이 \(AppIdentity.displayName) 도우미를 가리키게 돼요."
                    + (conflict.client == .claudeCode ? " claude mcp remove 뒤 add로 바꿔요." : " 바꾸기 전 파일은 같은 폴더에 백업해 둬요.")),
                primaryButton: .destructive(Text("\(AppIdentity.displayName)로 바꾸기")) { model.connect(conflict.client, replaceOther: true) },
                secondaryButton: .cancel(Text("그대로 두기"))
            )
        }
    }
}

private struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(F.sectionLabel)
            .tracking(0.4)
            .foregroundStyle(P.textTertiary)
            .padding(.top, 6)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - 위: 소개

private struct IntroCard: View {
    @Environment(AIConnectModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            IconChip(symbol: "link", color: P.teal, size: 46)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text("AI 앱에 \(AppIdentity.displayName)를 도구로 연결해요(MCP)")
                        .font(F.headline)
                        .foregroundStyle(P.text)
                    if model.isFakeHome { Badge(text: "시험용 가짜 홈", tone: .warning) }
                }
                Text("앱마다 ‘연결’을 한 번 누르면 돼요. “지금 뭘 비울 수 있어?”, “큰 파일 찾아 줘”에 AI가 \(AppIdentity.displayName)의 스캔으로 답하고, 정리는 이 맥의 확인 창에서 직접 누른 것만 해요.")
                    .font(F.body)
                    .foregroundStyle(P.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

// MARK: - 앱별 카드

private extension AIClient {
    var symbol: String {
        switch self {
        case .claudeDesktop: return "bubble.left.and.bubble.right"
        case .claudeCode: return "terminal"
        case .cursor: return "cursorarrow.rays"
        }
    }

    var tint: Color {
        switch self {
        case .claudeDesktop: return P.amber
        case .claudeCode: return P.violet
        case .cursor: return P.blueSoft
        }
    }

    /// 직접 설정할 때 어디에 넣는지
    var manualPlace: String {
        switch self {
        case .claudeDesktop: return "Settings › Developer › Edit Config로 연 파일에 넣어요"
        case .claudeCode: return "터미널에서 한 번 실행해요"
        case .cursor: return "~/.cursor/mcp.json에 넣어요"
        }
    }

    /// 다시 켜야 적용될 때 안내
    var restartHint: String {
        switch self {
        case .claudeDesktop: return "Claude를 다시 켜야 적용돼요"
        case .cursor: return "Cursor를 다시 켜면 적용돼요"
        case .claudeCode: return "새로 여는 Claude Code부터 적용돼요"
        }
    }
}

private struct ClientCard: View {
    @Environment(AIConnectModel.self) private var model
    let client: AIClient
    @State private var showManual = false

    private var status: MCPConnector.Status? { model.statuses[client] }
    private var state: MCPConnector.State? { status?.state }
    private var busy: Bool { model.busy == client }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconChip(symbol: client.symbol, color: client.tint, size: 38, dim: state == .notInstalled)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(client.name).font(F.rowTitle).foregroundStyle(P.text)
                        stateBadge
                    }
                    Text(detail).font(F.caption).foregroundStyle(P.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                actions
            }
            if let result = model.results[client] {
                ResultLine(ok: result.ok, text: result.message)
            }
            if model.needsRestart.contains(client) {
                restartRow
            }
            if let note = status?.note {
                ResultLine(ok: nil, text: note)
            }
            Rectangle().fill(P.divider).frame(height: 1)
            ManualSetup(key: client.id, place: client.manualPlace, snippet: model.snippet(client), expanded: $showManual)
        }
        .padding(16)
        .glassCard()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var stateBadge: some View {
        switch state {
        case nil: EmptyView()
        case .connected?: Badge(text: "연결됨", tone: .accent)
        case .notConnected?: Badge(text: "연결 안 됨", tone: .info)
        case .notInstalled?: Badge(text: "앱이 설치돼 있지 않음", tone: .info)
        case .otherEntry?: Badge(text: "다른 항목이 있음", tone: .warning)
        case .legacy?: Badge(text: "예전 이름으로 연결됨", tone: .warning)
        case .unreadable?: Badge(text: "설정을 읽을 수 없음", tone: .danger)
        }
    }

    private var detail: String {
        let place = client == .claudeCode ? "claude mcp · ~/.claude.json" : model.connector.configDisplay(client)
        switch state {
        case nil: return "확인하는 중…"
        case .connected?: return "\(AppIdentity.displayName)가 등록돼 있어요 · \(place)"
        case .notConnected?: return "‘연결’을 누르면 등록해요 · \(place)"
        case .notInstalled?:
            return client == .claudeCode ? "claude 명령과 ~/.claude.json을 찾지 못했어요" : "이 맥에서 \(client.name) 앱을 찾지 못했어요"
        case .otherEntry(let current)?: return "\(MCPConnector.serverName) 이름이 다른 것을 가리켜요: \(model.tilde(current))"
        case .legacy(let name)?:
            return "예전 이름 ‘\(name)’으로 등록돼 있어요. ‘새 이름으로 바꾸기’를 누르면 ‘\(MCPConnector.serverName)’로 바꿔요 · \(place)"
        case .unreadable(let why)?: return "\(model.connector.configDisplay(client)) · \(why)"
        }
    }

    @ViewBuilder private var actions: some View {
        if busy {
            HStack(spacing: 8) {
                Spinner()
                Text("처리 중").font(F.buttonSmall).foregroundStyle(P.textSecondary)
            }
            .frame(height: 34)
        } else {
            switch state {
            case .connected?:
                Button { model.disconnect(client) } label: { Label("연결 해제", systemImage: "link.badge.minus") }
                    .buttonStyle(GhostButtonStyle(height: 34))
                    .accessibilityLabel("\(client.name) 연결 해제")
                    .disabled(model.busy != nil)
            case .legacy?:
                // 새 이름으로 넣고 예전 항목을 뺀다(설정 파일은 한 번에 고치고 백업을 남긴다)
                Button { model.connect(client) } label: { Label("새 이름으로 바꾸기", systemImage: "arrow.triangle.2.circlepath") }
                    .buttonStyle(PrimaryButtonStyle(height: 34, font: F.buttonSmall))
                    .accessibilityLabel("\(client.name) 연결을 새 이름으로 바꾸기")
                    .lineLimit(1)
                    .fixedSize()
                    .disabled(model.busy != nil || !model.helperExists || status?.canConnect != true)
            case .notConnected?, .otherEntry?:
                Button { model.connect(client) } label: { Label("연결", systemImage: "link.badge.plus") }
                    .buttonStyle(PrimaryButtonStyle(height: 34, font: F.buttonSmall))
                    .accessibilityLabel("\(client.name) 연결")
                    .frame(width: 104)
                    .disabled(model.busy != nil || !model.helperExists || status?.canConnect != true)
            default:
                EmptyView()
            }
        }
    }

    private var restartRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.clockwise.circle.fill")
                .foregroundStyle(P.amber)
                .accessibilityHidden(true)
            Text(client.restartHint).font(F.bodyStrong).foregroundStyle(P.text)
            Spacer(minLength: 8)
            if client == .claudeDesktop {
                if model.restarting {
                    Spinner(color: P.amber)
                } else {
                    Button { model.restartClaude() } label: { Label("다시 켜기", systemImage: "arrow.clockwise") }
                        .buttonStyle(GhostButtonStyle(height: 30, prominent: true))
                        .help("Claude를 정상 종료한 뒤 다시 열어요. 저장하지 않은 내용이 있으면 Claude가 먼저 물어봐요.")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(P.amber.opacity(0.07), in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).strokeBorder(P.amber.opacity(0.22), lineWidth: 1))
    }
}

/// 버튼을 누른 결과 한 줄(ok가 nil이면 안내)
private struct ResultLine: View {
    let ok: Bool?
    let text: String

    private var symbol: String {
        switch ok {
        case nil: return "info.circle"
        case true?: return "checkmark.circle.fill"
        case false?: return "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch ok {
        case nil: return P.blueText
        case true?: return P.teal
        case false?: return P.amberText
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(text)
                .font(F.rowSubtitle)
                .foregroundStyle(P.text.opacity(0.78))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 접힌 "직접 설정하기": 넣을 내용과 복사 버튼
private struct ManualSetup: View {
    @Environment(AIConnectModel.self) private var model
    let key: String
    let place: String
    let snippet: String
    @Binding var expanded: Bool

    private var copied: Bool { model.copiedKey == key }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withMotion(Theme.Motion.snappy) { expanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text("직접 설정하기").font(F.buttonSmall)
                    Text("· \(place)").font(F.caption).foregroundStyle(P.textTertiary).lineLimit(1)
                }
                .foregroundStyle(P.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "펼침" : "접힘")
            if expanded {
                HStack(alignment: .top, spacing: 12) {
                    Text(snippet)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(P.text.opacity(0.82))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).strokeBorder(P.cardStroke, lineWidth: 1))
                    Button { model.copy(snippet, key: key) } label: {
                        Label(copied ? "복사됨" : "복사", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(GhostButtonStyle(prominent: copied))
                    .accessibilityLabel("설정 복사")
                }
                Text(pathHint)
                    .font(F.caption)
                    .foregroundStyle(P.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var pathHint: String {
        if model.linkState == .ours {
            return "경로는 이 맥의 홈 폴더(\(model.home.path))로 자동으로 채워져요."
        }
        return "경로는 이 맥에 맞게 자동으로 채워져요. \(model.linkDisplay) 링크가 아직 없어 앱 안의 도우미 경로를 넣었어요(‘연결’을 누르면 링크도 만들어요)."
    }
}

/// 그 밖의 앱: 버튼 연결 없이 직접 설정만
private struct OtherAppsCard: View {
    @Environment(AIConnectModel.self) private var model
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconChip(symbol: "puzzlepiece.extension", color: P.teal, size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text("그 밖의 앱").font(F.rowTitle).foregroundStyle(P.text)
                    Text("MCP를 지원하는 다른 앱에는 stdio 서버로 직접 넣어요(인자 없음)")
                        .font(F.caption).foregroundStyle(P.textSecondary)
                }
                Spacer(minLength: 0)
            }
            Rectangle().fill(P.divider).frame(height: 1)
            ManualSetup(key: "other", place: "앱의 MCP 설정에 넣어요", snippet: model.otherSnippet, expanded: $expanded)
        }
        .padding(16)
        .glassCard()
    }
}
