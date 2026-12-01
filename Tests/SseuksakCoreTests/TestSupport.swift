import Foundation
@testable import SseuksakCore

/// 시험마다 `FileManager.temporaryDirectory` 아래에 새 폴더를 만들고, 끝나면 그 폴더만 지운다.
/// 실제 홈 폴더는 건드리지 않는다.
final class TempDir {
    let url: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("sseuksak-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // /var → /private/var 같은 링크를 풀어 둔다
        url = URL(fileURLWithPath: PathGuard.realPath(base.path)!, isDirectory: true)
        precondition(url.path.contains("sseuksak-tests-"), "임시 폴더가 아닙니다")
    }

    deinit {
        // 잠가 둔 폴더가 있으면 풀고 지운다(임시 폴더 안에서만)
        if let e = FileManager.default.enumerator(atPath: url.path) {
            for case let rel as String in e {
                _ = chmod(url.appendingPathComponent(rel).path, 0o755)
            }
        }
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func file(_ relative: String, bytes: Int = 1000) throws -> URL {
        let target = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x61, count: bytes).write(to: target)
        return target
    }

    @discardableResult
    func dir(_ relative: String) throws -> URL {
        let target = url.appendingPathComponent(relative, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return target
    }

    @discardableResult
    func symlink(_ relative: String, to destination: URL) throws -> URL {
        let link = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)
        return link
    }

    func exists(_ relative: String) -> Bool {
        var st = stat()
        return lstat(url.appendingPathComponent(relative).path, &st) == 0
    }
}

/// 시험용 휴지통: 실제 휴지통 대신 임시 폴더 안의 `FakeTrash`로 옮긴다.
final class FakeTrasher: Trasher, @unchecked Sendable {
    let trashDir: URL
    private(set) var moved: [URL] = []

    init(trashDir: URL) {
        self.trashDir = trashDir
        try? FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
    }

    func moveToTrash(_ url: URL) throws {
        let dest = trashDir.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: dest)
        moved.append(url)
    }
}

/// 실제 휴지통을 부르면 시험이 실패하도록 하는 휴지통
struct ForbiddenTrasher: Trasher {
    struct Called: Error {}
    func moveToTrash(_ url: URL) throws { throw Called() }
}
