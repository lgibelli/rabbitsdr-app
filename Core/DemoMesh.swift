import CryptoKit
import Foundation

/// A made-up MeshCore radio for the demo and the tests. It answers as a real one does, byte for byte. Where else would its
/// stations be but in the Bermuda Triangle.
final class DemoMesh: MeshWire {
    struct Node {
        let name: String, kind: MeshCore.Station.Kind, place: (Double, Double)?, hops: Int, snr: Float, rssi: Int
        /// Made from the name, so that it's the same at every start.
        var key: Curve25519.Signing.PrivateKey { try! .init(rawRepresentation: Data(SHA256.hash(data: Data("SDRSpy demo \(name)".utf8)))) }
        var number: [UInt8] { Array(key.publicKey.rawRepresentation) }
    }
    static let nodes: [Node] = [
        .init(name: "Coconut Repeater", kind: .repeater, place: (25.06, -77.34), hops: 0, snr: 9.5, rssi: -71),
        .init(name: "Palm Tree 2", kind: .repeater, place: (26.53, -78.70), hops: 1, snr: 4.25, rssi: -98),
        .init(name: "Message in a Bottle", kind: .room, place: (25.73, -79.28), hops: 2, snr: 4, rssi: -99),
        .init(name: "Rain Gauge (empty)", kind: .sensor, place: (25.12, -76.17), hops: 1, snr: -3.5, rssi: -113),
        .init(name: "Robinson", kind: .person, place: (24.70, -77.80), hops: 1, snr: 8.75, rssi: -74),
        .init(name: "Friday", kind: .person, place: nil, hops: 2, snr: -7, rssi: -131),
    ]
    static let channels = ["Public", "#boats"]
    static let hz = 869_618_000.0

    // MARK: What it sends to the computer

    private static func join(_ parts: [UInt8]...) -> [UInt8] { parts.flatMap { $0 } }
    private static func four(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(v >> (8 * $0) & 255) } }
    private static func text(_ s: String, _ n: Int) -> [UInt8] { let b = Array(s.utf8.prefix(n - 1)); return b + [UInt8](repeating: 0, count: n - b.count) }
    private static func place(_ p: (Double, Double)?) -> [UInt8] { [p?.0 ?? 0, p?.1 ?? 0].flatMap { four(UInt32(bitPattern: Int32(($0 * 1e6).rounded()))) } }
    private static func time(_ d: Date) -> [UInt8] { four(UInt32(d.timeIntervalSince1970)) }
    private static func quarter(_ snr: Float) -> UInt8 { UInt8(bitPattern: Int8(snr * 4)) }

    static let hello = join([5, 1, 14, 22], Node(name: "SDRSpy demo", kind: .person, place: nil, hops: 0, snr: 0, rssi: 0).number, place((25.05, -77.35)), [0, 0, 0, 0], four(869_618), four(62_500), [8, 8], Array("Beach Chair".utf8))
    static let about = join([13, 10, 175, 8], four(0), text("1 Apr 2026", 12), text("Made-up radio", 40), text("v1.14.0", 20), [0, 0])
    static func channel(_ n: Int) -> [UInt8] { join([18, UInt8(n)], text(channels.indices.contains(n) ? channels[n] : "", 32), [UInt8](repeating: 7, count: 16)) }
    static func contact(_ n: Node, at t: Date, code: UInt8 = 3) -> [UInt8] {
        join([code], n.number, [UInt8(n.kind.rawValue), 0, 255], [UInt8](repeating: 0, count: 64), text(n.name, 32), time(t), place(n.place), time(t))
    }
    static func said(_ words: String, by name: String, on channel: Int, at t: Date, hops: Int = 1, snr: Float = 4.25) -> [UInt8] {
        join([17, quarter(snr), 0, 0, UInt8(channel), UInt8(hops), 0], time(t), Array("\(name): \(words)".utf8))
    }
    /// To the radio's owner alone. A room passes on what `author` wrote there.
    static func told(_ words: String, by n: Node, for author: Node? = nil, at t: Date) -> [UInt8] {
        join([16, quarter(n.snr), 0, 0], Array(n.number.prefix(6)), [255, author == nil ? 0 : 2], time(t), author.map { Array($0.number.prefix(4)) } ?? [], Array(words.utf8))
    }
    /// How a station announces itself, as it travels through the air.
    static func announcement(_ n: Node, at t: Date, hops: Int? = nil, head: [UInt8] = [0x11], size: Int = 1) -> [UInt8] {
        let flags = UInt8(n.kind.rawValue) | 0x80 | (n.place == nil ? 0 : 0x10), k = hops ?? n.hops
        let about = join([flags], n.place == nil ? [] : place(n.place), Array(n.name.utf8))
        let signature = Array(try! n.key.signature(for: join(n.number, time(t), about)))
        let marks = (0..<k * size).map { UInt8(17 * ($0 + 1) & 255) }
        return join(head, [UInt8(k | (size - 1) << 6)], marks, n.number, time(t), signature, about)
    }
    /// The radio passes on whatever it hears, with how strong it was.
    static func heard(_ packet: [UInt8], _ n: Node) -> [UInt8] { join([0x88, quarter(n.snr), UInt8(truncatingIfNeeded: n.rssi)], packet) }

    // MARK: How it answers

    private var waiting: [[UInt8]] = []
    /// Nobody asked yet, but it has something to say.
    func put(_ message: [UInt8]) -> [UInt8] { waiting.append(message); return [0x83] }

    func answers(_ c: [UInt8], at now: Date) -> [[UInt8]] {
        switch c.first {
        case 1 where c.count >= 8: return [Self.hello]
        case 22: return [Self.about]
        case 31 where c.count > 1: return [Int(c[1]) < 8 ? Self.channel(Int(c[1])) : [1, 2]]
        case 4:
            // The last one it doesn't know yet.
            let known = Self.nodes.dropLast().map { Self.contact($0, at: now.addingTimeInterval(-7_200)) }
            return [Self.join([2], Self.four(UInt32(known.count)))] + known + [Self.join([4], Self.time(now))]
        case 30: return [Self.nodes.first { $0.number == Array(c.dropFirst()) }.map { Self.contact($0, at: now) } ?? [1, 2]]
        case 10: return [waiting.isEmpty ? [10] : waiting.removeFirst()]
        default: return [[1, 1]]
        }
    }

    // MARK: In the demo

    private let queue: DispatchQueue?, received: (Data) -> Void
    private var clock: DispatchSourceTimer?, step = 0

    /// For tests, which ask it themselves.
    init() { queue = nil; received = { _ in } }
    init(queue: DispatchQueue, received: @escaping (Data) -> Void) {
        self.queue = queue; self.received = received
        let now = Date()
        _ = put(Self.said("Day 10,221. Still no ship.", by: "Robinson", on: 0, at: now.addingTimeInterval(-3_000)))
        _ = put(Self.told("Dear finder, please reply.", by: Self.nodes[2], for: Self.nodes[4], at: now.addingTimeInterval(-1_900)))
        _ = put(Self.said("Ship!", by: "Robinson", on: 1, at: now.addingTimeInterval(-700)))
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 2, repeating: 5)
        t.setEventHandler { [weak self] in self?.goOn() }
        t.resume(); clock = t
    }
    private static let talk: [(String, String, Int)] = [("Robinson", "It was a cloud.", 1), ("Friday", "Is it Friday already?", 0), ("Robinson", "You are Friday.", 0), ("Friday", "Every day?", 0), ("Robinson", "Has anybody seen my umbrella?", 0)]
    /// Every third time somebody writes. Otherwise stations announce themselves, the farther ones once more from another repeater.
    private func goOn() {
        defer { step += 1 }
        let now = Date(), k = step / 3
        if step % 3 == 2 {
            let t = Self.talk[k % Self.talk.count], n = Self.nodes.first { $0.name == t.0 }!
            return tell(put(Self.said(t.1, by: t.0, on: t.2, at: now, hops: n.hops, snr: n.snr)))
        }
        let n = Self.nodes[(2 * k + step % 3) % Self.nodes.count]
        tell(Self.heard(Self.announcement(n, at: now), n)); tell([0x80] + n.number)
        if n.hops > 0 { tell(Self.heard(Self.announcement(n, at: now, hops: n.hops + 2), n)) }
    }
    private func tell(_ f: [UInt8]) { received(MeshCore.Frames.wrap(f, ">")) }
    func send(_ d: Data) {
        let all = answers(Array(d.dropFirst(3)), at: Date())
        queue?.async { [weak self] in if self?.clock != nil { all.forEach { self?.tell($0) } } }
    }
    func close() { clock?.cancel(); clock = nil }
}
