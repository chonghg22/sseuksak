import Foundation
import SseuksakCore

/// 이 서버 프로세스가 만든 스캔 결과 · 제거 계획. 메모리에만 두고 정해진 시간이 지나면 버린다.
///
/// 지우는 도구는 경로를 받지 않는다. 여기 들어 있는 결과의 ID와 그 안의 항목 ID만 받는다.
/// 항목 ID에는 스캔마다 다른 꼬리표가 붙어 있어서 다른 스캔의 ID는 받아들이지 않는다.
struct StoredScan: Sendable {
    enum Kind: String, Sendable {
        case junk
        case largeFiles = "large_files"
        case appPlan = "app_plan"
    }

    enum Payload: Sendable {
        case junk(JunkScanResult)
        case largeFiles(LargeFileScanResult)
        case appPlan(AppRemovalPlan)
    }

    let id: String
    /// 항목 ID 꼬리표(스캔 ID의 일부)
    let tag: String
    let payload: Payload
    let created: Date
    let expires: Date
    /// 서버 항목 ID → Core 항목 ID
    let coreIDs: [String: String]
    /// Core 항목 ID → 서버 항목 ID
    let serverIDs: [String: String]
    /// 이미 지우거나 옮긴 항목(서버 ID)
    var processed: Set<String> = []

    var kind: Kind {
        switch payload {
        case .junk: return .junk
        case .largeFiles: return .largeFiles
        case .appPlan: return .appPlan
        }
    }
}

/// 미리보기 때 만든 실행 허락표. 한 번만 쓰이고, 정해진 시간이 지나면 끝나며, 그 선택 내용에 묶인다.
struct ConfirmToken: Sendable, Equatable {
    let token: String
    let tool: String
    let scanID: String
    let itemIDs: [String]
    let allowCaution: Bool
    let expires: Date
}

final class ScanStore: @unchecked Sendable {
    private let lock = NSLock()
    private var scans: [String: StoredScan] = [:]
    private var tokens: [String: ConfirmToken] = [:]
    /// 한 번에 들고 있는 최대 스캔 수(오래된 것부터 버린다)
    let capacity = 24

    /// 결과를 넣고 서버 항목 ID를 붙인다. `coreIDs`는 보여 줄 순서대로.
    func add(_ payload: StoredScan.Payload, prefix: String, itemPrefix: String, coreIDs: [String],
             now: Date, lifetime: TimeInterval) -> StoredScan {
        let random = ScanStore.randomHex(bytes: 12)
        let id = "\(prefix)_\(random)"
        let tag = String(random.prefix(6))
        var toCore: [String: String] = [:]
        var toServer: [String: String] = [:]
        for (index, coreID) in coreIDs.enumerated() {
            let serverID = "\(itemPrefix)\(index + 1)@\(tag)"
            toCore[serverID] = coreID
            toServer[coreID] = serverID
        }
        let scan = StoredScan(id: id, tag: tag, payload: payload, created: now, expires: now + lifetime,
                              coreIDs: toCore, serverIDs: toServer)
        lock.lock()
        defer { lock.unlock() }
        purge(now)
        scans[id] = scan
        if scans.count > capacity, let oldest = scans.values.min(by: { $0.created < $1.created }) {
            scans[oldest.id] = nil
        }
        return scan
    }

    enum LookupError: Error, Equatable {
        case unknown
        case expired
    }

    func scan(_ id: String, now: Date) -> Result<StoredScan, LookupError> {
        lock.lock()
        defer { lock.unlock() }
        guard let scan = scans[id] else { return .failure(.unknown) }
        guard scan.expires > now else {
            scans[id] = nil
            return .failure(.expired)
        }
        return .success(scan)
    }

    func markProcessed(_ scanID: String, ids: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        scans[scanID]?.processed.formUnion(ids)
    }

    // MARK: 토큰

    func issueToken(tool: String, scanID: String, itemIDs: [String], allowCaution: Bool,
                    now: Date, lifetime: TimeInterval) -> ConfirmToken {
        let token = ConfirmToken(token: "ct_" + ScanStore.randomHex(bytes: 16), tool: tool, scanID: scanID,
                                 itemIDs: itemIDs.sorted(), allowCaution: allowCaution, expires: now + lifetime)
        lock.lock()
        defer { lock.unlock() }
        purge(now)
        tokens[token.token] = token
        return token
    }

    enum TokenError: Error, Equatable {
        case unknown
        case expired
        case mismatch
    }

    /// 토큰을 꺼내 바로 없앤다(맞든 틀리든 한 번만 쓰인다). 선택 내용이 다르면 `mismatch`.
    func redeemToken(_ value: String, tool: String, scanID: String, itemIDs: [String], allowCaution: Bool,
                     now: Date) -> Result<ConfirmToken, TokenError> {
        lock.lock()
        defer { lock.unlock() }
        guard let token = tokens.removeValue(forKey: value) else { return .failure(.unknown) }
        guard token.expires > now else { return .failure(.expired) }
        guard token.tool == tool, token.scanID == scanID, token.itemIDs == itemIDs.sorted(),
              token.allowCaution == allowCaution else { return .failure(.mismatch) }
        return .success(token)
    }

    private func purge(_ now: Date) {
        scans = scans.filter { $0.value.expires > now }
        tokens = tokens.filter { $0.value.expires > now }
    }

    static func randomHex(bytes: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &generator)) }.joined()
    }
}
