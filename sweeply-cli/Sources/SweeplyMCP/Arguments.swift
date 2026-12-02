import Foundation

/// 도구 실행 중 모델에게 돌려줄 오류(`isError: true` 결과가 된다)
struct ToolFailure: Error {
    var message: String
    init(_ message: String) { self.message = message }
}

/// 도구 인자 읽기. 모르는 인자 · 틀린 형식은 `ToolFailure`로 알린다(모델이 고쳐서 다시 부를 수 있게).
struct Arguments {
    let values: [String: JSONValue]

    init(_ json: JSONValue?, allowed: [String]) throws {
        switch json {
        case nil, .null?:
            values = [:]
        case .object(let pairs)?:
            values = Dictionary(pairs, uniquingKeysWith: { _, last in last })
        default:
            throw ToolFailure("arguments must be an object")
        }
        let unknown = values.keys.filter { !allowed.contains($0) }.sorted()
        if !unknown.isEmpty {
            throw ToolFailure("Unknown argument(s): \(unknown.joined(separator: ", ")). Allowed: \(allowed.isEmpty ? "(none)" : allowed.joined(separator: ", ")).")
        }
    }

    private func present(_ key: String) -> JSONValue? {
        guard let value = values[key], value != .null else { return nil }
        return value
    }

    func string(_ key: String, required: Bool = false, maxLength: Int = 4096) throws -> String? {
        guard let value = present(key) else {
            if required { throw ToolFailure("Missing required argument: \(key)") }
            return nil
        }
        guard let s = value.stringValue else { throw ToolFailure("\(key) must be a string") }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if required, trimmed.isEmpty { throw ToolFailure("\(key) must not be empty") }
        guard trimmed.count <= maxLength else { throw ToolFailure("\(key) is too long") }
        return trimmed
    }

    func int(_ key: String, default defaultValue: Int, range: ClosedRange<Int>) throws -> Int {
        guard let value = present(key) else { return defaultValue }
        guard let i = value.intValue else { throw ToolFailure("\(key) must be an integer") }
        guard range.contains(Int(clamping: i)) else {
            throw ToolFailure("\(key) must be between \(range.lowerBound) and \(range.upperBound)")
        }
        return Int(i)
    }

    func number(_ key: String, default defaultValue: Double, range: ClosedRange<Double>) throws -> Double {
        guard let value = present(key) else { return defaultValue }
        guard let d = value.numberValue, d.isFinite else { throw ToolFailure("\(key) must be a number") }
        guard range.contains(d) else {
            throw ToolFailure("\(key) must be between \(formatNumber(range.lowerBound)) and \(formatNumber(range.upperBound))")
        }
        return d
    }

    func bool(_ key: String, default defaultValue: Bool) throws -> Bool {
        guard let value = present(key) else { return defaultValue }
        guard let b = value.boolValue else { throw ToolFailure("\(key) must be true or false") }
        return b
    }

    func stringArray(_ key: String, required: Bool, maxCount: Int) throws -> [String] {
        guard let value = present(key) else {
            if required { throw ToolFailure("Missing required argument: \(key)") }
            return []
        }
        guard let array = value.arrayValue else { throw ToolFailure("\(key) must be an array of strings") }
        var result: [String] = []
        for element in array {
            guard let s = element.stringValue else { throw ToolFailure("\(key) must contain only strings") }
            result.append(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if required, result.isEmpty { throw ToolFailure("\(key) must contain at least one ID") }
        guard result.count <= maxCount else { throw ToolFailure("\(key) may contain at most \(maxCount) IDs") }
        return result
    }

    func oneOf(_ key: String, _ options: [String], default defaultValue: String) throws -> String {
        guard let s = try string(key) else { return defaultValue }
        guard options.contains(s) else { throw ToolFailure("\(key) must be one of: \(options.joined(separator: ", "))") }
        return s
    }
}

func formatNumber(_ d: Double) -> String {
    d.rounded() == d ? String(Int64(d)) : String(d)
}
