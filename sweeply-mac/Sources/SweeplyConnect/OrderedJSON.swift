import Foundation

/// 남의 설정 파일을 고칠 때 쓰는 JSON 값. 키 순서와 숫자 표기를 그대로 지킨다.
///
/// 숫자는 읽은 글자 그대로 들고 있다가 그대로 쓴다(1.50 → 1.50, 1e3 → 1e3).
/// 같은 키가 두 번 나와도 둘 다 지킨다. 들여쓰기 같은 공백만 바뀐다.
public indirect enum OrderedJSON: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(String)
    case string(String)
    case array([OrderedJSON])
    case object([(key: String, value: OrderedJSON)])

    public static func == (a: OrderedJSON, b: OrderedJSON) -> Bool {
        switch (a, b) {
        case (.null, .null): return true
        case let (.bool(x), .bool(y)): return x == y
        case let (.number(x), .number(y)): return x == y
        case let (.string(x), .string(y)): return x == y
        case let (.array(x), .array(y)): return x == y
        case let (.object(x), .object(y)):
            return x.count == y.count && zip(x, y).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        default: return false
        }
    }

    public subscript(key: String) -> OrderedJSON? {
        guard case .object(let pairs) = self else { return nil }
        return pairs.last { $0.key == key }?.value
    }

    public var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    public var isObject: Bool { if case .object = self { return true }; return false }

    /// 키를 바꾸거나(마지막 것을) 끝에 더한 새 객체
    public func setting(_ key: String, _ value: OrderedJSON) -> OrderedJSON {
        guard case .object(var pairs) = self else { return self }
        if let i = pairs.lastIndex(where: { $0.key == key }) { pairs[i].value = value } else { pairs.append((key, value)) }
        return .object(pairs)
    }

    /// 키를 모두 뺀 새 객체
    public func removing(_ key: String) -> OrderedJSON {
        guard case .object(let pairs) = self else { return self }
        return .object(pairs.filter { $0.key != key })
    }

    // MARK: 쓰기

    /// 두 칸 들여쓰기, 끝에 줄바꿈
    public var pretty: String {
        var out = ""
        write(&out, level: 0)
        return out + "\n"
    }

    private func write(_ out: inout String, level: Int) {
        let pad = String(repeating: "  ", count: level + 1)
        let closePad = String(repeating: "  ", count: level)
        switch self {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .number(let n): out += n
        case .string(let s): OrderedJSON.writeString(s, &out)
        case .array(let items):
            if items.isEmpty { out += "[]"; return }
            out += "[\n"
            for (i, item) in items.enumerated() {
                out += pad
                item.write(&out, level: level + 1)
                out += i < items.count - 1 ? ",\n" : "\n"
            }
            out += closePad + "]"
        case .object(let pairs):
            if pairs.isEmpty { out += "{}"; return }
            out += "{\n"
            for (i, pair) in pairs.enumerated() {
                out += pad
                OrderedJSON.writeString(pair.key, &out)
                out += ": "
                pair.value.write(&out, level: level + 1)
                out += i < pairs.count - 1 ? ",\n" : "\n"
            }
            out += closePad + "}"
        }
    }

    static func writeString(_ s: String, _ out: inout String) {
        out += "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 || scalar == "\u{2028}" || scalar == "\u{2029}" {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }

    // MARK: 읽기

    public struct ParseError: Error, Equatable, CustomStringConvertible {
        public var message: String
        /// 1부터 센 줄 번호
        public var line: Int
        public var description: String { "\(line)번째 줄: \(message)" }
    }

    /// 엄격한 JSON(RFC 8259). 주석 · 끝의 쉼표는 받지 않는다.
    public static func parse(_ text: String) throws -> OrderedJSON {
        var parser = Parser(Array(text.utf8))
        parser.skipSpace()
        let value = try parser.value(depth: 0)
        parser.skipSpace()
        guard parser.atEnd else { throw parser.error("값 뒤에 남은 글자가 있음") }
        return value
    }

    private struct Parser {
        let bytes: [UInt8]
        var i = 0
        init(_ bytes: [UInt8]) {
            self.bytes = bytes
            // UTF-8 BOM은 건너뛴다
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { i = 3 }
        }

        var atEnd: Bool { i >= bytes.count }

        func error(_ message: String) -> ParseError {
            ParseError(message: message, line: bytes[..<min(i, bytes.count)].filter { $0 == 0x0A }.count + 1)
        }

        mutating func skipSpace() {
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 }
        }

        mutating func expect(_ literal: String, _ value: OrderedJSON) throws -> OrderedJSON {
            let lit = Array(literal.utf8)
            guard i + lit.count <= bytes.count, Array(bytes[i..<i + lit.count]) == lit else { throw error("알 수 없는 값") }
            i += lit.count
            return value
        }

        mutating func value(depth: Int) throws -> OrderedJSON {
            guard depth < 100 else { throw error("너무 깊게 겹쳐 있음") }
            guard i < bytes.count else { throw error("값이 없음") }
            switch bytes[i] {
            case UInt8(ascii: "{"): return try object(depth: depth)
            case UInt8(ascii: "["): return try array(depth: depth)
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): return try expect("true", .bool(true))
            case UInt8(ascii: "f"): return try expect("false", .bool(false))
            case UInt8(ascii: "n"): return try expect("null", .null)
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return try number()
            default: throw error("알 수 없는 글자")
            }
        }

        mutating func object(depth: Int) throws -> OrderedJSON {
            i += 1
            var pairs: [(key: String, value: OrderedJSON)] = []
            skipSpace()
            if i < bytes.count, bytes[i] == UInt8(ascii: "}") { i += 1; return .object(pairs) }
            while true {
                skipSpace()
                guard i < bytes.count, bytes[i] == UInt8(ascii: "\"") else { throw error("객체의 키가 문자열이 아님") }
                let key = try string()
                skipSpace()
                guard i < bytes.count, bytes[i] == UInt8(ascii: ":") else { throw error("':'가 없음") }
                i += 1
                skipSpace()
                pairs.append((key, try value(depth: depth + 1)))
                skipSpace()
                guard i < bytes.count else { throw error("객체가 닫히지 않음") }
                if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                if bytes[i] == UInt8(ascii: "}") { i += 1; return .object(pairs) }
                throw error("',' 또는 '}'가 없음")
            }
        }

        mutating func array(depth: Int) throws -> OrderedJSON {
            i += 1
            var items: [OrderedJSON] = []
            skipSpace()
            if i < bytes.count, bytes[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
            while true {
                skipSpace()
                items.append(try value(depth: depth + 1))
                skipSpace()
                guard i < bytes.count else { throw error("배열이 닫히지 않음") }
                if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                if bytes[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
                throw error("',' 또는 ']'가 없음")
            }
        }

        mutating func number() throws -> OrderedJSON {
            let start = i
            func digits() -> Int {
                let s = i
                while i < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[i]) { i += 1 }
                return i - s
            }
            if bytes[i] == UInt8(ascii: "-") { i += 1 }
            guard i < bytes.count else { throw error("숫자가 잘못됨") }
            if bytes[i] == UInt8(ascii: "0") { i += 1 } else if digits() == 0 { throw error("숫자가 잘못됨") }
            if i < bytes.count, bytes[i] == UInt8(ascii: ".") {
                i += 1
                guard digits() > 0 else { throw error("숫자가 잘못됨") }
            }
            if i < bytes.count, bytes[i] == UInt8(ascii: "e") || bytes[i] == UInt8(ascii: "E") {
                i += 1
                if i < bytes.count, bytes[i] == UInt8(ascii: "+") || bytes[i] == UInt8(ascii: "-") { i += 1 }
                guard digits() > 0 else { throw error("숫자가 잘못됨") }
            }
            return .number(String(decoding: bytes[start..<i], as: UTF8.self))
        }

        mutating func hex4() throws -> UInt32 {
            guard i + 4 <= bytes.count, let v = UInt32(String(decoding: bytes[i..<i + 4], as: UTF8.self), radix: 16) else {
                throw error("\\u 뒤가 16진수 네 자리가 아님")
            }
            i += 4
            return v
        }

        mutating func string() throws -> String {
            i += 1
            var out = String.UnicodeScalarView()
            var run = i
            func flush(_ end: Int) throws {
                guard run < end else { return }
                guard let s = String(bytes: bytes[run..<end], encoding: .utf8) else { throw error("UTF-8이 아님") }
                out.append(contentsOf: s.unicodeScalars)
            }
            while true {
                guard i < bytes.count else { throw error("문자열이 닫히지 않음") }
                let b = bytes[i]
                if b == UInt8(ascii: "\"") {
                    try flush(i)
                    i += 1
                    return String(out)
                }
                if b < 0x20 { throw error("문자열 안에 제어 문자") }
                if b == UInt8(ascii: "\\") {
                    try flush(i)
                    i += 1
                    guard i < bytes.count else { throw error("문자열이 닫히지 않음") }
                    let e = bytes[i]
                    i += 1
                    switch e {
                    case UInt8(ascii: "\""): out.append("\"")
                    case UInt8(ascii: "\\"): out.append("\\")
                    case UInt8(ascii: "/"): out.append("/")
                    case UInt8(ascii: "b"): out.append("\u{08}")
                    case UInt8(ascii: "f"): out.append("\u{0C}")
                    case UInt8(ascii: "n"): out.append("\n")
                    case UInt8(ascii: "r"): out.append("\r")
                    case UInt8(ascii: "t"): out.append("\t")
                    case UInt8(ascii: "u"):
                        var code = try hex4()
                        if (0xD800...0xDBFF).contains(code), i + 6 <= bytes.count,
                           bytes[i] == UInt8(ascii: "\\"), bytes[i + 1] == UInt8(ascii: "u") {
                            i += 2
                            let low = try hex4()
                            if (0xDC00...0xDFFF).contains(low) {
                                code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                            } else {
                                out.append("\u{FFFD}")
                                code = low
                            }
                        }
                        out.append(Unicode.Scalar(code) ?? "\u{FFFD}")
                    default: throw error("알 수 없는 이스케이프")
                    }
                    run = i
                    continue
                }
                i += 1
            }
        }
    }
}
