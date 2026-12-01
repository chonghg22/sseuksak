import Foundation
import Testing
@testable import SseuksakCore

@Suite("경로 검사")
struct PathGuardTests {
    @Test func 루트_안의_항목은_허용() throws {
        let t = try TempDir()
        let root = try t.dir("root")
        let file = try t.file("root/a/b.txt")
        let g = PathGuard(allowedRoots: [root])
        #expect(g.check(file) == .success(file.path))
        #expect(g.check(root.appendingPathComponent("a")) == .success(root.appendingPathComponent("a").path))
    }

    @Test func 허용_루트_자체는_거부() throws {
        let t = try TempDir()
        let root = try t.dir("root")
        let g = PathGuard(allowedRoots: [root])
        #expect(g.check(root) == .failure(.isAllowedRoot))
        // 끝에 / 나 . 이 붙어도 같다
        #expect(g.check(URL(fileURLWithPath: root.path + "/.")) == .failure(.isAllowedRoot))
    }

    @Test func 루트_밖은_거부() throws {
        let t = try TempDir()
        let root = try t.dir("root")
        let outside = try t.file("other/secret.txt")
        // 이름 앞부분만 같은 형제 폴더(root2)도 밖이다
        let sibling = try t.file("root2/x.txt")
        let g = PathGuard(allowedRoots: [root])
        #expect(g.check(outside) == .failure(.outsideAllowedRoots))
        #expect(g.check(sibling) == .failure(.outsideAllowedRoots))
    }

    @Test func 점점_성분은_거부() throws {
        let t = try TempDir()
        let root = try t.dir("root")
        try t.file("other/secret.txt")
        let g = PathGuard(allowedRoots: [root])
        let sneaky = URL(fileURLWithPath: root.path + "/../other/secret.txt")
        #expect(g.check(sneaky) == .failure(.invalidComponent))
    }

    @Test func 없는_항목은_거부() throws {
        let t = try TempDir()
        let root = try t.dir("root")
        let g = PathGuard(allowedRoots: [root])
        #expect(g.check(root.appendingPathComponent("nope")) == .failure(.notFound))
    }

    @Test func 시스템_폴더와_보호_폴더는_거부() throws {
        let t = try TempDir()
        let home = try t.dir("home")
        let docs = try t.dir("home/Documents")
        let g = PathGuard(allowedRoots: [t.url, URL(fileURLWithPath: "/")], protected: [home, docs])
        #expect(g.check(home) == .failure(.protectedPath))
        #expect(g.check(docs) == .failure(.protectedPath))
        // 대소문자만 다른 경로도 보호(대소문자 구분 없는 디스크)
        #expect(g.check(URL(fileURLWithPath: t.url.path + "/HOME")) == .failure(.protectedPath))
        #expect(g.check(URL(fileURLWithPath: "/")) == .failure(.protectedPath))
        #expect(g.check(URL(fileURLWithPath: "/System")) == .failure(.protectedPath))
        #expect(g.check(URL(fileURLWithPath: "/Library")) == .failure(.protectedPath))
        #expect(g.check(URL(fileURLWithPath: "/Applications")) == .failure(.protectedPath))
        #expect(g.check(URL(fileURLWithPath: "/Users")) == .failure(.protectedPath))
        #expect(g.check(URL(fileURLWithPath: "/System/Library")) == .failure(.systemArea))
        #expect(g.check(URL(fileURLWithPath: "/usr/bin")) == .failure(.systemArea))
    }

    @Test func 상대_경로는_거부() {
        let g = PathGuard(allowedRoots: [])
        #expect(g.check(URL(string: "relative/path")!) == .failure(.notAbsolute))
        #expect(g.check(URL(string: "https://example.com/a")!) == .failure(.notAbsolute))
    }

    @Test func 심볼릭_링크를_거쳐_밖으로_나가면_거부() throws {
        let t = try TempDir()
        let root = try t.dir("root")
        let outsideDir = try t.dir("outside")
        try t.file("outside/secret.txt")
        try t.symlink("root/escape", to: outsideDir)
        let g = PathGuard(allowedRoots: [root])
        let throughLink = URL(fileURLWithPath: root.path + "/escape/secret.txt")
        #expect(g.check(throughLink) == .failure(.outsideAllowedRoots))
    }

    @Test func 심볼릭_링크_자체는_따라가지_않고_허용() throws {
        let t = try TempDir()
        let root = try t.dir("root")
        let outsideDir = try t.dir("outside")
        let link = try t.symlink("root/link", to: outsideDir)
        let g = PathGuard(allowedRoots: [root])
        // 링크가 가리키는 곳(outside)이 아니라 링크 자신의 위치로 판단한다
        #expect(g.check(link) == .success(link.path))
    }

    @Test func 링크로_된_허용_루트는_쓰지_않는다() throws {
        let t = try TempDir()
        // 루트 자체가 링크: ~/.cache → ~/Documents/Projects 같은 경우
        let projects = try t.dir("home/Documents/Projects")
        let file = try t.file("home/Documents/Projects/app/main.swift")
        let linkedRoot = try t.symlink("home/.cache", to: projects)
        // 루트의 부모가 링크: ~/.npm → 다른 곳, 루트는 ~/.npm/_cacache
        try t.dir("elsewhere/_cacache")
        let inner = try t.file("elsewhere/_cacache/x")
        try t.symlink("home/.npm", to: t.url.appendingPathComponent("elsewhere"))
        let viaParent = t.url.appendingPathComponent("home/.npm/_cacache")

        let g = PathGuard(allowedRoots: [linkedRoot, viaParent])
        #expect(g.allowedRoots.isEmpty)
        #expect(g.check(file) == .failure(.outsideAllowedRoots))
        #expect(g.check(URL(fileURLWithPath: linkedRoot.path + "/app")) == .failure(.outsideAllowedRoots))
        #expect(g.check(URL(fileURLWithPath: viaParent.path + "/x")) == .failure(.outsideAllowedRoots))
        #expect(g.check(inner) == .failure(.outsideAllowedRoots))
    }

    @Test func 허용_루트는_검사할_때마다_다시_읽는다() throws {
        let t = try TempDir()
        let root = t.url.appendingPathComponent("later")
        let g = PathGuard(allowedRoots: [root])
        #expect(g.allowedRoots.isEmpty)
        let file = try t.file("later/a.txt")
        #expect(g.check(file) == .success(file.path))
        // 나중에 링크로 바뀌면 더는 쓰지 않는다
        try FileManager.default.moveItem(at: root, to: t.url.appendingPathComponent("moved"))
        try t.symlink("later", to: t.url.appendingPathComponent("moved"))
        #expect(g.check(URL(fileURLWithPath: root.path + "/a.txt")) == .failure(.outsideAllowedRoots))
    }

    @Test func 조합형과_완성형_이름은_같은_경로로_본다() throws {
        let t = try TempDir()
        let nfd = "캐시 폴더".decomposedStringWithCanonicalMapping
        let nfc = "캐시 폴더".precomposedStringWithCanonicalMapping
        try t.file("\(nfd)/a.bin")
        let g = PathGuard(allowedRoots: [t.url.appendingPathComponent(nfc)],
                          protected: [t.url.appendingPathComponent(nfc)])
        #expect(g.allowedRoots.count == 1)
        #expect(g.check(t.url.appendingPathComponent("\(nfc)/a.bin")).isSuccess)
        #expect(g.check(t.url.appendingPathComponent(nfd)) == .failure(.isAllowedRoot))
    }

    @Test func 실제_환경의_허용_루트_구성() {
        let loc = UserLocations(home: URL(fileURLWithPath: "/nonexistent-home-for-test"))
        // 정크 삭제 루트에는 홈 · Library 자체가 없다
        #expect(!loc.junkDeleteRoots.contains(loc.home))
        #expect(!loc.junkDeleteRoots.contains(loc.library))
        #expect(loc.protectedFolders.contains(loc.home))
        #expect(loc.protectedFolders.contains(loc.caches))
    }
}

extension Result {
    var isSuccess: Bool { if case .success = self { return true } else { return false } }
}
