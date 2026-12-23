import Foundation

/// What the page gets, written as JSON. A small writer of its own: what comes from the air may hold anything, and here it is
/// plain to see that nothing of it gets out of its quotation marks.
enum JSON: ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral, ExpressibleByStringLiteral, ExpressibleByStringInterpolation, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral, ExpressibleByNilLiteral {
    case null, bool(Bool), number(Double), text(String), list([JSON]), object([(String, JSON)])

    init(dictionaryLiteral all: (String, JSON)...) { self = .object(all) }
    init(arrayLiteral all: JSON...) { self = .list(all) }
    init(stringLiteral s: String) { self = .text(s) }
    init(integerLiteral n: Int) { self = .number(Double(n)) }
    init(floatLiteral v: Double) { self = .number(v) }
    init(booleanLiteral b: Bool) { self = .bool(b) }
    init(nilLiteral: ()) { self = .null }

    init(_ v: String?) { self = v.map(JSON.text) ?? .null }
    init(_ v: Bool?) { self = v.map(JSON.bool) ?? .null }
    init(_ v: Int?) { self = v.map { .number(Double($0)) } ?? .null }
    init(_ v: Double?) { self = v.map(JSON.number) ?? .null }
    init(_ v: Float?) { self = v.map { .number((Double($0) * 1_000).rounded() / 1_000) } ?? .null }
    /// Seconds since 1970, from which the browser makes the time of day where it is.
    init(_ v: Date?) { self = v.map { $0 == .distantPast || $0 == .distantFuture ? .null : .number(($0.timeIntervalSince1970 * 1_000).rounded() / 1_000) } ?? .null }
    init(_ v: [String]) { self = .list(v.map(JSON.text)) }
    init<T>(_ all: some Sequence<T>, _ how: (T) -> JSON) { self = .list(all.map(how)) }

    /// More of them behind those there are.
    func with(_ more: [(String, JSON)]) -> JSON { if case .object(let all) = self { .object(all + more) } else { self } }

    var data: Data { var out: [UInt8] = []; out.reserveCapacity(4_096); write(&out); return Data(out) }
    var written: String { String(decoding: data, as: UTF8.self) }

    private func write(_ out: inout [UInt8]) {
        switch self {
        case .null: out += "null".utf8
        case .bool(let b): out += (b ? "true" : "false").utf8
        case .number(let v):
            if !v.isFinite { out += "null".utf8 } else if v == v.rounded(), abs(v) < 1e15 { out += String(Int(v)).utf8 } else { out += "\(v)".utf8 }
        case .text(let s): Self.write(s, &out)
        case .list(let all):
            out.append(0x5B)
            for (i, v) in all.enumerated() { if i > 0 { out.append(0x2C) }; v.write(&out) }
            out.append(0x5D)
        case .object(let all):
            out.append(0x7B)
            var isFirst = true
            for (k, v) in all {
                // What isn't there isn't sent.
                if case .null = v { continue }
                if !isFirst { out.append(0x2C) }
                isFirst = false
                Self.write(k, &out); out.append(0x3A); v.write(&out)
            }
            out.append(0x7D)
        }
    }
    /// Also <, > and & are written as numbers, so that it would do no harm even inside a page.
    private static func write(_ s: String, _ out: inout [UInt8]) {
        let hex = Array("0123456789abcdef".utf8)
        func code(_ v: UInt16) { out += [0x5C, 0x75, hex[Int(v >> 12)], hex[Int(v >> 8 & 15)], hex[Int(v >> 4 & 15)], hex[Int(v & 15)]] }
        out.append(0x22)
        for u in s.unicodeScalars {
            switch u.value {
            case 0x22: out += [0x5C, 0x22]
            case 0x5C: out += [0x5C, 0x5C]
            case 0..<0x20, 0x7F, 0x3C, 0x3E, 0x26, 0x2028, 0x2029: code(UInt16(u.value))
            default: out += UTF8.encode(u)!
            }
        }
        out.append(0x22)
    }
}
