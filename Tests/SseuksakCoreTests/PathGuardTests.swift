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

    @Test func 링크로_된_루트도_표준화() throws {
        let t = try TempDir()
        let realRoot = try t.dir("real-root")
        let linkedRoot = try t.symlink("linked-root", to: realRoot)
        let file = try t.file("real-root/a.txt")
        let g = PathGuard(allowedRoots: [linkedRoot])
        #expect(g.allowedRoots == [realRoot.path])
        #expect(g.check(file) == .success(file.path))
        #expect(g.check(URL(fileURLWithPath: linkedRoot.path + "/a.txt")) == .success(file.path))
        // 링크 경로로 루트 자체를 가리켜도 거부
        #expect(g.check(linkedRoot) == .failure(.outsideAllowedRoots) || g.check(linkedRoot) == .failure(.isAllowedRoot))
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
