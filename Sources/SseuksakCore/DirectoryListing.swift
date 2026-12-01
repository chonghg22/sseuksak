import Foundation

/// 폴더 바로 아래 항목 목록. 권한 문제로 못 읽으면 `.unreadable`.
enum Listing {
    case missing
    case unreadable
    case entries([URL])
}

enum DirectoryListing {
    static func children(of url: URL, includeHidden: Bool = true) -> Listing {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return .missing }
        guard isDir.boolValue else { return .missing }
        do {
            let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
            let list = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: options)
            return .entries(list.sorted { $0.path < $1.path })
        } catch {
            return .unreadable
        }
    }

    /// 심볼릭 링크가 아닌 진짜 폴더인지
    static func isRealDirectory(_ url: URL) -> Bool {
        guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return v.isDirectory == true && v.isSymbolicLink != true
    }
}
