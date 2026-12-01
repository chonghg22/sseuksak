import AppKit
import Observation
import SseuksakCore
import SwiftUI

private typealias P = Theme.Palette
private typealias F = Theme.Font

/// AI 연결(MCP) 화면의 상태: 도우미가 있는지, `~/.local/bin` 링크가 이 앱을 가리키는지, 설정에 넣을 경로
@MainActor
@Observable
final class AIConnectModel {
    enum LinkState: Equatable {
        /// 링크가 이 앱의 도우미를 가리킨다
        case ours
        /// 다른 쓱싹(예전 위치)을 가리킨다
        case otherSseuksak(String)
        /// 쓱싹이 아닌 다른 것이 있다(건드리지 않는다)
        case foreign
        case missing
    }

    static let serverName = "sseuksak"
    static let helperName = "sseuksak-mcp"

    var helperExists = false
    var linkState: LinkState = .missing
    var linkError: String?
    /// 방금 복사한 설정(잠깐 "복사됨"을 보여 준다)
    var copiedKey: String?

    /// 앱과 같은 폴더의 도우미(번들이면 Contents/MacOS, 개발 빌드면 같은 빌드 폴더)
    var helperURL: URL {
        (Bundle.main.executableURL ?? Bundle.main.bundleURL).deletingLastPathComponent().appendingPathComponent(Self.helperName)
    }

    var linkURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/\(Self.helperName)")
    }

    /// 설정에 넣을 실행 경로: 링크가 이 앱을 가리키면 링크(한글 · 공백 없는 경로), 아니면 도우미 자체
    var commandPath: String { linkState == .ours ? linkURL.path : helperURL.path }

    var linkDisplay: String { "~/.local/bin/\(Self.helperName)" }

    func refresh() {
        helperExists = FileManager.default.isExecutableFile(atPath: helperURL.path)
        let path = linkURL.path
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) {
            let resolved = URL(fileURLWithPath: target, relativeTo: linkURL.deletingLastPathComponent()).standardizedFileURL.path
            if resolved == helperURL.standardizedFileURL.path {
                linkState = .ours
            } else if resolved.hasSuffix(".app/Contents/MacOS/\(Self.helperName)") {
                linkState = .otherSseuksak(resolved)
            } else {
                linkState = .foreign
            }
        } else {
            var st = stat()
            linkState = lstat(path, &st) == 0 ? .foreign : .missing
        }
    }

    /// 링크를 만든다(없을 때, 또는 다른 위치의 쓱싹을 가리킬 때만). 셸 설정은 건드리지 않는다.
    func createLink() {
        linkError = nil
        refresh()
        let fm = FileManager.default
        do {
            switch linkState {
            case .ours: return
            case .foreign:
                linkError = "\(linkDisplay)에 다른 파일이 있어 그대로 두었어요."
                return
            case .otherSseuksak:
                try fm.removeItem(at: linkURL)
            case .missing:
                break
            }
            try fm.createDirectory(at: linkURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: helperURL.path)
        } catch {
            linkError = "링크를 만들지 못했어요: \(error.localizedDescription)"
        }
        refresh()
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

    // MARK: 앱별 설정

    struct Target: Identifiable {
        let id: String
        let name: String
        let symbol: String
        let tint: Color
        /// 어디에 넣는지(한 줄)
        let place: String
        let snippet: String
    }

    var jsonSnippet: String {
        """
        {
          "mcpServers": {
            "\(Self.serverName)": {
              "command": "\(jsonEscaped(commandPath))"
            }
          }
        }
        """
    }

    var targets: [Target] {
        [
            Target(id: "claude-desktop", name: "Claude Desktop", symbol: "bubble.left.and.bubble.right", tint: P.amber,
                   place: "Settings › Developer › Edit Config",
                   snippet: jsonSnippet),
            Target(id: "claude-code", name: "Claude Code", symbol: "terminal", tint: P.violet,
                   place: "터미널에서 한 번 실행해요",
                   snippet: "claude mcp add --scope user \(Self.serverName) -- \(shellQuoted(commandPath))"),
            Target(id: "cursor", name: "Cursor", symbol: "cursorarrow.rays", tint: P.blueSoft,
                   place: "~/.cursor/mcp.json에 넣어요",
                   snippet: jsonSnippet),
            Target(id: "other", name: "그 밖의 앱", symbol: "puzzlepiece.extension", tint: P.teal,
                   place: "stdio 서버로 등록해요(인자 없음)",
                   snippet: """
                   {
                     "type": "stdio",
                     "command": "\(jsonEscaped(commandPath))",
                     "args": []
                   }
                   """),
        ]
    }

    private func jsonEscaped(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func shellQuoted(_ s: String) -> String {
        let safe = s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "/._-~".unicodeScalars.contains($0) }
        return safe ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// AI 연결: 무엇인지, 도우미가 준비됐는지, 앱별 설정 복사
struct AIConnectView: View {
    @Environment(AIConnectModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(title: "AI 연결", subtitle: "Claude · Cursor 같은 AI 앱이 쓱싹으로 살펴보고, 확인한 것만 정리해요") {
                Button { model.refresh() } label: { Label("새로 고침", systemImage: "arrow.clockwise") }
                    .buttonStyle(GhostButtonStyle())
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    IntroCard()
                    if let error = model.linkError {
                        NoticeCard(tone: .warning, symbol: "exclamationmark", title: "링크를 만들지 않았어요", message: error,
                                   onClose: { model.linkError = nil })
                    }
                    Text("앱별 설정")
                        .font(F.sectionLabel)
                        .tracking(0.4)
                        .foregroundStyle(P.textTertiary)
                        .padding(.top, 6)
                        .padding(.leading, 4)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(model.targets) { target in
                            TargetCard(target: target)
                        }
                    }
                    NoticeCard(tone: .info, symbol: "lock.shield",
                               title: "지우기는 늘 이 맥에서 직접 눌러야 해요",
                               message: "AI는 경로를 넘길 수 없고, 스캔한 목록의 항목만 고를 수 있어요. 미리보기를 보여 준 뒤 이 맥 화면에 확인 창이 뜨고, 거기서 누르지 않으면 아무것도 지우지 않아요. 도우미는 AI 앱이 띄우므로 그 앱의 폴더 접근 권한을 따라요(휴지통 · Safari 캐시까지 보려면 AI 앱에 전체 디스크 접근 권한).")
                }
                .padding(.bottom, 8)
            }
            .darkScroll()
            .fadeBottomEdge()
        }
        .mainContainer(maxWidth: 1180)
        .onAppear { model.refresh() }
    }
}

// MARK: - 위: 소개 · 상태

private struct IntroCard: View {
    @Environment(AIConnectModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                IconChip(symbol: "link", color: P.teal, size: 46)
                VStack(alignment: .leading, spacing: 5) {
                    Text("AI 앱에 쓱싹을 도구로 연결해요(MCP)")
                        .font(F.headline)
                        .foregroundStyle(P.text)
                    Text("“지금 뭘 비울 수 있어?”, “큰 파일 찾아 줘”, “이 앱 지우면 뭐가 같이 지워져?”에 AI가 쓱싹의 스캔으로 답해요. 정리는 AI가 보여 준 미리보기에 동의하고, 이 맥의 확인 창에서 직접 누른 것만 해요.")
                        .font(F.body)
                        .foregroundStyle(P.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Rectangle().fill(P.divider).frame(height: 1)
            HStack(spacing: 12) {
                StatusPill(title: "MCP 도우미", ok: model.helperExists,
                           detail: model.helperExists ? "앱 안에 들어 있어요" : "이 빌드에는 없어요")
                StatusPill(title: model.linkDisplay, ok: model.linkState == .ours, detail: linkDetail)
                Spacer(minLength: 8)
                if model.helperExists, model.linkState != .ours, model.linkState != .foreign {
                    Button { model.createLink() } label: { Label("링크 만들기", systemImage: "link.badge.plus") }
                        .buttonStyle(GhostButtonStyle(prominent: true))
                        .help("\(model.linkDisplay) → 이 앱의 도우미. 셸 설정은 바꾸지 않아요.")
                }
            }
        }
        .padding(18)
        .glassCard()
    }

    private var linkDetail: String {
        switch model.linkState {
        case .ours: return "이 앱을 가리켜요"
        case .otherSseuksak: return "다른 위치의 쓱싹을 가리켜요"
        case .foreign: return "다른 파일이 있어요 · 앱 안 경로로 등록해요"
        case .missing: return "없어요 · 앱 안 경로로 등록해도 돼요"
        }
    }
}

private struct StatusPill: View {
    let title: String
    let ok: Bool
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill((ok ? P.teal : P.amber).opacity(0.16)).frame(width: 26, height: 26)
                Image(systemName: ok ? "checkmark" : "exclamationmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(ok ? P.teal : P.amberText)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(F.bodyStrong).foregroundStyle(P.text).lineLimit(1)
                Text(detail).font(F.caption).foregroundStyle(P.textSecondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(P.cardFillDim, in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).strokeBorder(P.cardStroke, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 앱별 카드

private struct TargetCard: View {
    @Environment(AIConnectModel.self) private var model
    let target: AIConnectModel.Target

    private var copied: Bool { model.copiedKey == target.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconChip(symbol: target.symbol, color: target.tint, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.name).font(F.rowTitle).foregroundStyle(P.text)
                    Text(target.place).font(F.caption).foregroundStyle(P.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button { model.copy(target.snippet, key: target.id) } label: {
                    Label(copied ? "복사됨" : "복사", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(GhostButtonStyle(prominent: copied))
                .accessibilityLabel("\(target.name) 설정 복사")
            }
            Text(target.snippet)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(P.text.opacity(0.82))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous).strokeBorder(P.cardStroke, lineWidth: 1))
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .glassCard()
    }
}
