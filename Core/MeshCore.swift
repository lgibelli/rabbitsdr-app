import CryptoKit
import Foundation

/// MeshCore, a network of small LoRa radios that pass each other's messages on. The app doesn't decode LoRa: a MeshCore
/// radio on USB does. This speaks with it, as MeshCore's companion protocol says: https://docs.meshcore.io/companion_protocol/
enum MeshCore {
    /// The radio, as it introduces itself.
    struct Radio: Equatable {
        var name: String, hz: Double, width: Double, spreading: Int
        var model: String?, version: String?
    }

    struct Station: Identifiable, Codable, Equatable {
        enum Kind: Int, Codable { case unknown, person, repeater, room, sensor }
        /// Its public key, which never changes. Names aren't unique.
        var id: String
        var name: String, kind: Kind
        var latitude: Double?, longitude: Double?
        /// Nil if only the radio knows it, from before.
        var heard: Date?
        /// How the last hop arrived, which may be from a repeater.
        var snr: Float?, rssi: Int?
        /// How many repeaters passed it on.
        var hops: Int?
        /// What its own clock showed. The same announcement arrives again from other repeaters.
        var announced: UInt32?

        /// Of several copies of one announcement, the one that came the shortest way counts.
        mutating func learn(_ new: Station) {
            // The radio's list can be older than what was heard since.
            if new.heard == nil, let a = announced, let b = new.announced, b < a { return }
            let isCopy = announced != nil && announced == new.announced, before = self
            self = new
            if new.name.isEmpty { name = before.name }
            if new.kind == .unknown { kind = before.kind }
            heard = [before.heard, new.heard].compactMap { $0 }.max()
            guard new.hops == nil || isCopy && (before.hops ?? .max) <= new.hops! else { return }
            (snr, rssi, hops) = (before.snr, before.rssi, before.hops)
        }
    }

    // MARK: On the cable

    /// A serial port knows no messages, only bytes. So each message has a sign for its direction and its length in front.
    struct Frames {
        private var rest: [UInt8] = []
        static func wrap(_ f: [UInt8], _ sign: Character = "<") -> Data { Data([sign.asciiValue!, UInt8(f.count & 255), UInt8(f.count >> 8)] + f) }

        /// Whatever else the radio prints, such as when it starts, is skipped. No message is longer than 176 bytes, so the
        /// second byte of the length is always 0.
        mutating func add(_ d: Data) -> [[UInt8]] {
            rest += d
            var out: [[UInt8]] = [], i = 0
            while rest.count - i >= 3 {
                let n = Int(rest[i + 1])
                guard rest[i] == UInt8(ascii: ">"), rest[i + 2] == 0, n > 0 else { i += 1; continue }
                guard rest.count - i >= 3 + n else { break }
                out.append(Array(rest[i + 3..<i + 3 + n])); i += 3 + n
            }
            rest.removeFirst(i)
            return out
        }
    }

    private static func number(_ b: [UInt8], _ i: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(b[i + $1]) << (8 * $1) } }
    /// Up to the first zero. Names are cut to a number of bytes, which can split the last letter.
    private static func words(_ b: ArraySlice<UInt8>) -> String {
        var s = String(decoding: b.prefix { $0 != 0 }, as: UTF8.self)
        while s.last == "\u{FFFD}" { s.removeLast() }
        return String(s.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) && $0 != "\u{200D}" ? " " : Character($0) }).trimmingCharacters(in: .whitespaces)
    }
    /// Stations that don't know where they are say 0, 0.
    private static func place(_ b: [UInt8], _ i: Int) -> (Double, Double)? {
        let y = Double(Int32(bitPattern: number(b, i))) / 1e6, x = Double(Int32(bitPattern: number(b, i + 4))) / 1e6
        return abs(y) <= 90 && abs(x) <= 180 && (y != 0 || x != 0) ? (y, x) : nil
    }
    static func hex(_ b: some Sequence<UInt8>) -> String { b.map { String(format: "%02x", $0) }.joined() }

    // MARK: From the air

    /// Who a station is, as it announces itself to everybody.
    struct Packet {
        /// Nil if the packet says only which way it still has to go.
        let hops: Int?
        private let type: Int, payload: [UInt8]

        init?(_ b: [UInt8]) {
            guard let head = b.first, head >> 6 == 0 else { return nil }
            let route = head & 3, at = route == 0 || route == 3 ? 5 : 1
            guard b.count > at else { return nil }
            let n = Int(b[at] & 63), size = Int(b[at] >> 6) + 1, end = at + 1 + n * size
            guard size < 4, n * size <= 64, b.count >= end else { return nil }
            hops = route < 2 || n == 0 ? n : nil
            (type, payload) = (Int(head >> 2 & 15), Array(b[end...]))
        }

        /// Only if the signature fits: the radio passes on everything it hears, also what arrived damaged.
        var station: Station? {
            guard type == 4, payload.count > 100 else { return nil }
            let about = Array(payload[100...].prefix(32)), flags = about[0]
            guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: payload[..<32]), key.isValidSignature(payload[36..<100], for: payload[..<36] + about) else { return nil }
            var i = 1, at: (Double, Double)?
            if flags & 0x10 != 0 { guard about.count >= 9 else { return nil }; at = MeshCore.place(about, 1); i = 9 }
            i += (flags & 0x20 != 0 ? 2 : 0) + (flags & 0x40 != 0 ? 2 : 0)
            return Station(id: hex(payload[..<32]), name: flags & 0x80 != 0 && i < about.count ? words(about[i...]) : "", kind: .init(rawValue: Int(flags & 15)) ?? .unknown,
                           latitude: at?.0, longitude: at?.1, hops: hops, announced: number(payload, 32))
        }
    }

    // MARK: The conversation with the radio

    /// Asks the radio one thing at a time, and nothing that would make it send or change its settings.
    final class Session {
        enum Event {
            case radio(Radio)
            /// Nobody answers, at least not the way a MeshCore radio does.
            case silent
            /// All that waited has been read.
            case listening
            /// From the radio's list, or just received.
            case known(Station), heard(Station)
            /// With `waited`, it arrived before anybody asked for it.
            case message(Message, waited: Bool)
            /// Something arrived by radio, whatever it was.
            case packet
        }
        enum Command: Equatable {
            case hello, query, channel(Int), stations, station(String), next
            var bytes: [UInt8] {
                switch self {
                case .hello: [1] + [UInt8](repeating: 0, count: 7) + Array("SDRSpy".utf8)
                case .query: [22, 3]        // 3: the version of the protocol that tells how strong a message was
                case .channel(let n): [31, UInt8(n)]
                case .stations: [4]
                case .station(let key): [30] + stride(from: 0, to: key.count, by: 2).compactMap { UInt8(key.dropFirst($0).prefix(2), radix: 16) }
                case .next: [10]
                }
            }
        }
        static let patience = 3.0, pulse = 60.0

        private let send: (Data) -> Void, tell: (Event) -> Void
        private var frames = Frames(), queue: [Command] = [], asked: (command: Command, at: Date, times: Int)?, checked = Date.distantPast
        private var radio: Radio?, channels: [Int: String] = [:], names: [String: String] = [:], isSetUp = false, isCurrent = false
        /// Announcements whose strength is known already.
        private var fresh: [String: Date] = [:]

        init(send: @escaping (Data) -> Void, tell: @escaping (Event) -> Void) { self.send = send; self.tell = tell }

        func begin(at now: Date) {
            frames = Frames(); asked = nil; isSetUp = false; isCurrent = false; checked = now
            queue = [.hello, .query]
            askNext(now)
        }
        private func want(_ c: Command) { if asked?.command != c, !queue.contains(c) { queue.append(c) } }
        private func askNext(_ now: Date) {
            guard asked == nil, !queue.isEmpty else { return }
            let c = queue.removeFirst()
            asked = (c, now, 1)
            send(Frames.wrap(c.bytes))
        }
        private func answered(_ now: Date, _ fits: (Command) -> Bool) {
            if let a = asked, fits(a.command) { asked = nil }
        }

        /// To be called every second or so. A radio that was just plugged in or reset takes a moment until it answers.
        func tick(at now: Date) {
            if let a = asked {
                guard now.timeIntervalSince(a.at) >= Self.patience else { return }
                frames = Frames()
                let isVital = a.command == .hello || a.command == .query
                if a.times == 3, isVital { tell(.silent); if a.command == .query { return begin(at: now) } }
                if a.times < 3 || isVital { asked = (a.command, now, a.times + 1); return send(Frames.wrap(a.command.bytes)) }
                asked = nil
            } else if now.timeIntervalSince(checked) >= Self.pulse {
                // Still there? After a reset it has also forgotten which protocol was agreed on.
                checked = now; want(.query); want(.next)
            }
            askNext(now)
        }

        func received(_ d: Data, at now: Date) {
            for f in frames.add(d) { read(f, now) }
            askNext(now)
        }

        private func read(_ f: [UInt8], _ now: Date) {
            switch f[0] {
            case 1, 15: answered(now) { $0 != .hello && $0 != .query }       // it can't, or doesn't have it
            case 2: asked?.at = now
            case 3:
                guard let s = station(f) else { return }
                names[s.id] = s.name
                if asked?.command == .station(s.id) { asked = nil; var s = s; s.heard = now; tell(.heard(s)) } else { asked?.at = now; tell(.known(s)) }
            case 4: answered(now) { $0 == .stations }
            case 5:
                guard f.count >= 58 else { return }
                let new = Radio(name: words(f[58...]), hz: Double(number(f, 48)) * 1_000, width: Double(number(f, 52)), spreading: Int(f[56]), model: radio?.model, version: radio?.version)
                radio = new; tell(.radio(new))
                answered(now) { $0 == .hello }
            case 7, 8, 16, 17, 27:
                answered(now) { $0 == .next }
                if let m = message(f, now) { tell(.message(m, waited: !isCurrent)) }
                want(.next)
            case 10:
                answered(now) { $0 == .next }
                if !isCurrent { isCurrent = true; tell(.listening) }
            case 13:
                answered(now) { $0 == .query }
                if f.count >= 80, var r = radio { r.model = words(f[20..<60]); r.version = words(f[60..<80]); if r != radio { radio = r; tell(.radio(r)) } }
                guard !isSetUp else { return }
                isSetUp = true
                queue = (0..<(f.count > 3 && f[1] >= 3 ? min(64, Int(f[3])) : 8)).map(Command.channel) + [.stations, .next]
            case 18:
                // The key of the channel follows its name. It's nobody's business here.
                guard f.count >= 34 else { return }
                channels[Int(f[1])] = words(f[2..<34])
                answered(now) { $0 == .channel(Int(f[1])) }
            case 0x80:
                guard f.count >= 33 else { return }
                let key = hex(f[1..<33])
                if fresh[key].map({ now.timeIntervalSince($0) > 10 }) ?? true { want(.station(key)) }
            case 0x83: want(.next)
            case 0x88:
                tell(.packet)
                guard f.count > 3, let s = Packet(Array(f[3...]))?.station else { return }
                var heard = s
                heard.heard = now; heard.snr = Float(Int8(bitPattern: f[1])) / 4
                // Weaker than -128 dBm doesn't fit into the byte and comes out above 0.
                heard.rssi = { $0 > 0 ? $0 - 256 : $0 }(Int(Int8(bitPattern: f[2])))
                names[s.id] = s.name; fresh = fresh.filter { now.timeIntervalSince($0.value) <= 10 }; fresh[s.id] = now
                tell(.heard(heard))
            case 0x8A:
                guard var s = station(f) else { return }
                names[s.id] = s.name; s.heard = now
                tell(.heard(s))
            default: break
            }
        }

        private func station(_ f: [UInt8]) -> Station? {
            guard f.count >= 144 else { return nil }
            let at = place(f, 136)
            return Station(id: hex(f[1..<33]), name: words(f[100..<132]), kind: .init(rawValue: Int(f[33])) ?? .unknown, latitude: at?.0, longitude: at?.1, announced: number(f, 132))
        }

        private func message(_ f: [UInt8], _ now: Date) -> Message? {
            guard f[0] != 27, let hz = radio?.hz else { return nil }        // 27: data for other programs
            let hasStrength = f[0] >= 16, isPrivate = f[0] == 7 || f[0] == 16, at = hasStrength ? 4 : 1, kind = at + (isPrivate ? 7 : 2)
            guard f.count > kind + 5 else { return nil }
            let sent = Date(timeIntervalSince1970: Double(number(f, kind + 1))), isSigned = isPrivate && f[kind] == 2, begin = kind + 5 + (isSigned ? 4 : 0)
            guard f.count > begin else { return nil }
            var text = words(f[begin...]), from: String?, to: String?
            func name(_ key: ArraySlice<UInt8>) -> String { let k = hex(key); return names.first { $0.key.hasPrefix(k) }.flatMap { $0.value.isEmpty ? nil : $0.value } ?? k }
            if isPrivate {
                from = name(f[at..<at + 6])
                // In a room, others write, and the room passes it on with the first bytes of their number.
                if isSigned { to = from; from = name(f[begin - 4..<begin]) }
            } else {
                to = channels[Int(f[at])].flatMap { $0.isEmpty ? nil : $0 } ?? "channel \(f[at])"
                if let r = text.range(of: ": "), r.lowerBound > text.startIndex, text[..<r.lowerBound].utf8.count <= 32 { from = String(text[..<r.lowerBound]); text = String(text[r.upperBound...]) }
            }
            // What waited in the radio came earlier. Its time is the sender's, if their clock can be right.
            let isLikely = !isCurrent && sent < now && now.timeIntervalSince(sent) < 30 * 86_400
            return Message(time: isLikely ? sent : now, hz: hz, kind: .mesh, from: from, to: to, text: text, snr: hasStrength ? Float(Int8(bitPattern: f[1])) / 4 : nil)
        }
    }
}

/// What a radio's answers come from: a serial port, or the made-up radio of the demo.
protocol MeshWire: AnyObject {
    func send(_ d: Data)
    func close()
}

/// Keeps the conversation with one radio going. Everything happens on a thread of its own, also what is told.
final class MeshLink {
    private let queue = DispatchQueue(label: "meshcore", qos: .utility)
    private var wire: MeshWire?, session: MeshCore.Session?, clock: DispatchSourceTimer?

    typealias Open = (_ queue: DispatchQueue, _ received: @escaping (Data) -> Void, _ ended: @escaping () -> Void) throws -> MeshWire
    /// `ended` says why nothing more comes, unless `close` was called.
    init(_ open: @escaping Open, tell: @escaping (MeshCore.Session.Event) -> Void, ended: @escaping (String?) -> Void) {
        queue.async { [self] in
            let s = MeshCore.Session(send: { [weak self] in self?.wire?.send($0) }, tell: tell)
            do { wire = try open(queue, { [weak self] in self?.session?.received($0, at: Date()) }, { [weak self] in if self?.wire != nil { self?.stop(); ended(nil) } }) } catch { return ended(error.localizedDescription) }
            session = s
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
            t.setEventHandler { [weak self] in self?.session?.tick(at: Date()) }
            t.resume(); clock = t
            s.begin(at: Date())
        }
    }
    private func stop() { clock?.cancel(); clock = nil; session = nil; wire?.close(); wire = nil }
    func close() { queue.async { [self] in stop() } }
}
