import Foundation

/// What everybody who listens in a browser gets: the sound, and the lines of the waterfall. Each piece begins with a letter
/// for its kind and three bytes for its length.
final class Air: @unchecked Sendable {
    static let shared = Air()
    /// Somebody who listens. A slow one loses pieces instead of holding up the others.
    final class Listener {
        private let lock = NSCondition()
        private var waiting: [Data] = [], isOver = false
        fileprivate func give(_ d: Data) { lock.lock(); if waiting.count > 100 { waiting.removeFirst(50) }; waiting.append(d); lock.signal(); lock.unlock() }
        /// Everything that came since the last time, or nothing after so many seconds. Nil once the program ends.
        func next(within seconds: Double) -> Data? {
            lock.lock(); defer { lock.unlock() }
            let limit = Date(timeIntervalSinceNow: seconds)
            while waiting.isEmpty, !isOver { if !lock.wait(until: limit) { break } }
            if isOver { return nil }
            defer { waiting = [] }
            return waiting.reduce(Data(), +)
        }
        func end() { lock.lock(); isOver = true; lock.signal(); lock.unlock() }
    }

    private let lock = NSLock()
    private var listeners: [ObjectIdentifier: Listener] = [:], lines: [Data] = [], since = Date()
    /// So many listen, and since when it is that many.
    var audience: (count: Int, since: Date) { lock.withLock { (listeners.count, since) } }

    func join() -> Listener {
        let l = Listener()
        lock.withLock {
            // The waterfall doesn't begin empty for whoever comes later.
            for line in lines { l.give(line) }
            listeners[ObjectIdentifier(l)] = l; since = Date()
        }
        return l
    }
    func leave(_ l: Listener) { lock.withLock { listeners[ObjectIdentifier(l)] = nil; since = Date() } }
    func endAll() { for l in lock.withLock({ Array(listeners.values) }) { l.end() } }

    private static func piece(_ kind: Character, _ body: Data) -> Data {
        let n = body.count
        return Data([kind.asciiValue!, UInt8(n >> 16 & 255), UInt8(n >> 8 & 255), UInt8(n & 255)]) + body
    }
    private func send(_ d: Data) { for l in listeners.values { l.give(d) } }

    /// 48,000 samples a second, two bytes each, the lower one first.
    func sound(_ x: [Float]) {
        var d = Data(capacity: 2 * x.count)
        for v in x {
            let i = UInt16(bitPattern: Int16(max(-1, min(1, v.isFinite ? v : 0)) * 32_767))
            d.append(UInt8(i & 255)); d.append(UInt8(i >> 8))
        }
        lock.withLock { send(Self.piece("s", d)) }
    }
    /// What was sent and not heard yet doesn't count any more.
    func cut() { lock.withLock { send(Self.piece("c", Data())) } }

    func line(_ levels: [UInt8], centre: Double) {
        let d = Self.piece("w", withUnsafeBytes(of: centre.bitPattern.littleEndian) { Data($0) } + Data(levels))
        lock.withLock { lines.append(d); if lines.count > Waterfall.height { lines.removeFirst() }; send(d) }
    }
    func clear() { lock.withLock { lines = []; send(Self.piece("e", Data())) } }
}
