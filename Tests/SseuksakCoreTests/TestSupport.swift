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

extension TempDir {
    @discardableResult
    func hardlink(_ relative: String, to existing: URL) throws -> URL {
        let link = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: existing, to: link)
        return link
    }
}

/// 시험용 디스크 이미지. 임시 폴더 안에 작은 이미지를 만들어 임시 폴더 안에 붙이고, 끝나면 떼어 낸다.
/// (다른 볼륨 · 대소문자 구분 볼륨 시험용. 관리자 권한이 필요 없다.)
final class DiskImage {
    let mountPoint: URL
    private var attached = false

    /// - Parameter fileSystem: 예: "APFS", "Case-sensitive APFS"
    init(in t: TempDir, name: String, fileSystem: String = "APFS", mountAt relative: String) throws {
        precondition(t.url.path.contains("sseuksak-tests-"))
        let image = t.url.appendingPathComponent("\(name).dmg")
        mountPoint = try t.dir(relative)
        try DiskImage.run(["create", "-size", "8m", "-fs", fileSystem, "-volname", name, "-quiet", image.path])
        try DiskImage.run(["attach", "-nobrowse", "-noautoopen", "-quiet", "-mountpoint", mountPoint.path, image.path])
        attached = true
    }

    deinit { detach() }

    func detach() {
        guard attached else { return }
        attached = false
        try? DiskImage.run(["detach", "-force", "-quiet", mountPoint.path])
    }

    struct Failed: Error, CustomStringConvertible {
        var description: String
    }

    static func run(_ arguments: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw Failed(description: "hdiutil \(arguments.first ?? "") 실패(\(p.terminationStatus))")
        }
    }

    static func device(of url: URL) -> dev_t? {
        var st = stat()
        return lstat(url.path, &st) == 0 ? st.st_dev : nil
    }
}

/// 폴더 아래 모든 항목의 상태(종류 · 크기 · 내용 · 링크 대상). 정리 전후를 견줘 바뀐 것이 없는지 본다.
func snapshot(_ root: URL, excluding: [URL] = []) -> [String: String] {
    var result: [String: String] = [:]
    let excluded = excluding.map { $0.standardizedFileURL.path }
    func walk(_ dir: URL, _ rel: String) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in names.sorted() {
            let child = dir.appendingPathComponent(name)
            let key = rel.isEmpty ? name : rel + "/" + name
            if excluded.contains(child.standardizedFileURL.path) { continue }
            var st = stat()
            guard lstat(child.path, &st) == 0 else { continue }
            switch st.st_mode & S_IFMT {
            case S_IFLNK:
                result[key] = "link:" + ((try? FileManager.default.destinationOfSymbolicLink(atPath: child.path)) ?? "?")
            case S_IFDIR:
                result[key] = "dir"
                walk(child, key)
            default:
                let data = (try? Data(contentsOf: child)) ?? Data()
                var hash: UInt64 = 0xcbf29ce484222325
                data.withUnsafeBytes { for b in $0 { hash = (hash ^ UInt64(b)) &* 0x100000001b3 } }
                result[key] = "file:\(data.count):\(hash)"
            }
        }
    }
    walk(root, "")
    return result
}
