import XCTest

/// Talks with the made-up radio, since no real one takes part in the tests.
final class MeshCoreTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    private typealias Event = MeshCore.Session.Event

    /// A session with a radio at the other end of the cable, and what came of it.
    private final class Talk {
        let radio = DemoMesh()
        var asked: [[UInt8]] = [], events: [Event] = [], answers = true
        private(set) var session: MeshCore.Session!
        private var ways: [Data] = []
        init() { session = .init(send: { [unowned self] in ways.append($0) }, tell: { [unowned self] in events.append($0) }) }
        /// Until nobody has anything left to say.
        func go(at t: Date) {
            while !ways.isEmpty {
                let d = ways.removeFirst()
                XCTAssertEqual(d.first, UInt8(ascii: "<")); XCTAssertEqual(Int(d[1]) + Int(d[2]) << 8, d.count - 3)
                let c = Array(d.dropFirst(3))
                asked.append(c)
                if answers { for f in radio.answers(c, at: t) { session.received(MeshCore.Frames.wrap(f, ">"), at: t) } }
            }
        }
        func hear(_ f: [UInt8], at t: Date) { session.received(MeshCore.Frames.wrap(f, ">"), at: t); go(at: t) }
        var messages: [(Message, Bool)] { events.compactMap { if case .message(let m, let w) = $0 { (m, w) } else { nil } } }
        var heard: [MeshCore.Station] { events.compactMap { if case .heard(let s) = $0 { s } else { nil } } }
        var known: [MeshCore.Station] { events.compactMap { if case .known(let s) = $0 { s } else { nil } } }
        var silences: Int { events.count { if case .silent = $0 { true } else { false } } }
        var isListening: Bool { events.contains { if case .listening = $0 { true } else { false } } }
    }
    private func started(_ waiting: [[UInt8]] = []) -> Talk {
        let t = Talk()
        waiting.forEach { _ = t.radio.put($0) }
        t.session.begin(at: t0); t.go(at: t0)
        return t
    }
    private func node(_ name: String) -> DemoMesh.Node { DemoMesh.nodes.first { $0.name.hasPrefix(name) }! }

    func testItLearnsWhatTheRadioKnows() throws {
        let t = started(), radio = try XCTUnwrap(t.events.compactMap { if case .radio(let r) = $0 { r } else { nil } }.last)
        XCTAssertEqual(radio, .init(name: "Beach Chair", hz: 869_618_000, width: 62_500, spreading: 8, model: "Made-up radio", version: "v1.14.0"))
        XCTAssertEqual(t.known.map(\.name), ["Coconut Repeater", "Palm Tree 2", "Message in a Bottle", "Rain Gauge (empty)", "Robinson"])
        XCTAssertEqual(t.known.map(\.kind), [.repeater, .repeater, .room, .sensor, .person])
        XCTAssertEqual(t.known[0].latitude!, 25.06, accuracy: 1e-6); XCTAssertEqual(t.known[0].longitude!, -77.34, accuracy: 1e-6)
        XCTAssertNil(t.known[0].heard, "the radio knew it before")
        XCTAssertTrue(t.isListening); XCTAssertEqual(t.silences, 0)
    }

    func testItNeverAsksTheRadioToSendOrToChange() {
        let t = started([DemoMesh.said("Ship!", by: "Robinson", on: 1, at: t0)])
        t.hear([0x80] + node("Friday").number, at: t0)
        for s in stride(from: 1.0, to: 400, by: 1) { t.session.tick(at: t0.addingTimeInterval(s)); t.go(at: t0.addingTimeInterval(s)) }
        // Hello, the radio's data, a channel, the list of stations, one station, the next message.
        XCTAssertEqual(Set(t.asked.map { $0[0] }), [1, 22, 31, 4, 30, 10])
    }

    func testMessagesSayWhoWroteThemWhereAndHowStrongTheyCame() throws {
        let hour = t0.addingTimeInterval(-3_600)
        let t = started([DemoMesh.said("Day 10,221: still no ship.", by: "Robinson", on: 0, at: hour), DemoMesh.told("Dear finder", by: node("Message"), for: node("Robinson"), at: hour)])
        XCTAssertEqual(t.messages.map(\.0.text), ["Day 10,221: still no ship.", "Dear finder"])
        XCTAssertEqual(t.messages.map(\.0.from), ["Robinson", "Robinson"]); XCTAssertEqual(t.messages.map(\.0.to), ["Public", "Message in a Bottle"])
        XCTAssertEqual(t.messages.map(\.0.time), [hour, hour], "they waited in the radio"); XCTAssertEqual(t.messages.map(\.1), [true, true])
        XCTAssertEqual(t.messages[0].0.snr, 4.25); XCTAssertEqual(t.messages[0].0.hz, 869_618_000); XCTAssertEqual(t.messages[0].0.kind, .mesh)
        XCTAssertEqual(t.messages[0].0.meaning, "To everybody on Public"); XCTAssertEqual(t.messages[0].0.line, "Robinson: Day 10,221: still no ship.")

        let now = t0.addingTimeInterval(50)
        t.hear(t.radio.put(DemoMesh.said("It was a cloud ☁️", by: "Robinson", on: 1, at: hour, snr: -7.5)), at: now)
        t.hear(t.radio.put(DemoMesh.told("Psst", by: node("Coconut"), at: hour)), at: now)
        let new = t.messages.suffix(2).map(\.0)
        XCTAssertEqual(new.map(\.text), ["It was a cloud ☁️", "Psst"]); XCTAssertEqual(new.map(\.to), ["#boats", nil]); XCTAssertEqual(new.map(\.from), ["Robinson", "Coconut Repeater"])
        XCTAssertEqual(new.map(\.time), [now, now], "their clock may be wrong, but they came just now"); XCTAssertEqual(new[0].snr, -7.5)
        XCTAssertEqual(new[1].meaning, "Only to your radio"); XCTAssertEqual(new[1].calls, [])
        XCTAssertEqual(t.messages.suffix(2).map(\.1), [false, false])
    }

    /// Firmware that doesn't know the newer protocol leaves out the strength.
    func testMessagesWithoutStrengthAreRead() {
        let t = started(), f = DemoMesh.said("Ship!", by: "Robinson", on: 1, at: t0), p = DemoMesh.told("Psst", by: node("Coconut"), at: t0)
        t.hear([8] + f[4...], at: t0); t.hear([7] + p[4...], at: t0)
        XCTAssertEqual(t.messages.map(\.0.text), ["Ship!", "Psst"]); XCTAssertEqual(t.messages.map(\.0.snr), [nil, nil]); XCTAssertEqual(t.messages.map(\.0.to), ["#boats", nil])
    }

    func testStationsAnnounceThemselves() throws {
        let t = started(), n = node("Rain"), f = node("Friday")
        t.hear(DemoMesh.heard(DemoMesh.announcement(n, at: t0), n), at: t0)
        var s = try XCTUnwrap(t.heard.last)
        XCTAssertEqual(s.name, "Rain Gauge (empty)"); XCTAssertEqual(s.kind, .sensor); XCTAssertEqual(s.hops, 1); XCTAssertEqual(s.snr, -3.5); XCTAssertEqual(s.rssi, -113); XCTAssertEqual(s.heard, t0)
        XCTAssertEqual(s.latitude!, 25.12, accuracy: 1e-6); XCTAssertEqual(s.longitude!, -76.17, accuracy: 1e-6)
        XCTAssertEqual(s.id, MeshCore.hex(n.number))
        // It doesn't say where it is, and so weak that the number doesn't fit into its byte.
        t.hear(DemoMesh.heard(DemoMesh.announcement(f, at: t0), f), at: t0)
        s = try XCTUnwrap(t.heard.last); XCTAssertNil(s.latitude); XCTAssertEqual(s.rssi, -131); XCTAssertEqual(s.snr, -7)
        // The other ways in which a packet can travel.
        XCTAssertEqual(MeshCore.Packet(DemoMesh.announcement(n, at: t0, hops: 3, size: 2))?.station?.hops, 3)
        XCTAssertEqual(MeshCore.Packet(DemoMesh.announcement(n, at: t0, hops: 4, head: [0x10, 1, 2, 3, 4], size: 3))?.station?.hops, 4)
        XCTAssertEqual(MeshCore.Packet(DemoMesh.announcement(n, at: t0, hops: 0, head: [0x12]))?.station?.hops, 0)
        XCTAssertNotNil(MeshCore.Packet(DemoMesh.announcement(n, at: t0, hops: 2, head: [0x12]))?.station); XCTAssertNil(MeshCore.Packet(DemoMesh.announcement(n, at: t0, hops: 2, head: [0x12]))?.station?.hops)
    }

    func testWhatArrivedDamagedIsNoStation() {
        let n = node("Robinson"), good = DemoMesh.announcement(n, at: t0)
        XCTAssertEqual(MeshCore.Packet(good)?.station?.name, "Robinson")
        for i in stride(from: 3, to: good.count, by: 7) { var b = good; b[i] ^= 4; XCTAssertNil(MeshCore.Packet(b)?.station, "byte \(i)") }
    }

    func testTheRadioIsAskedAboutAStationItDoesntTellMoreOf() {
        let t = started(), n = node("Coconut")
        t.hear([0x80] + n.number, at: t0)
        XCTAssertEqual(t.heard.map(\.name), ["Coconut Repeater"]); XCTAssertEqual(t.heard.first?.heard, t0)
        // With the announcement itself there is nothing left to ask.
        let before = t.asked.count
        t.hear(DemoMesh.heard(DemoMesh.announcement(n, at: t0), n), at: t0); t.hear([0x80] + n.number, at: t0)
        XCTAssertEqual(t.asked.count, before)
        t.hear(DemoMesh.contact(node("Friday"), at: t0, code: 0x8A), at: t0)
        XCTAssertEqual(t.heard.last?.name, "Friday")
    }

    func testTheShortestWayCounts() {
        func s(_ announced: UInt32, hops: Int?, snr: Float?, at t: Double?, name: String = "A") -> MeshCore.Station {
            .init(id: "1", name: name, kind: .repeater, latitude: 1, longitude: 2, heard: t.map { t0.addingTimeInterval($0) }, snr: snr, rssi: nil, hops: hops, announced: announced)
        }
        var a = s(100, hops: 1, snr: 5, at: 0)
        a.learn(s(100, hops: 3, snr: 9, at: 2)); XCTAssertEqual(a.hops, 1); XCTAssertEqual(a.snr, 5); XCTAssertEqual(a.heard, t0.addingTimeInterval(2))
        a.learn(s(100, hops: 0, snr: -2, at: 3)); XCTAssertEqual(a.hops, 0); XCTAssertEqual(a.snr, -2)
        a.learn(s(200, hops: 4, snr: 8, at: 90, name: "B")); XCTAssertEqual(a.hops, 4); XCTAssertEqual(a.name, "B")
        a.learn(s(200, hops: nil, snr: nil, at: 91, name: "")); XCTAssertEqual(a.hops, 4); XCTAssertEqual(a.snr, 8); XCTAssertEqual(a.name, "B")
        let before = a
        a.learn(s(150, hops: nil, snr: nil, at: nil, name: "Old")); XCTAssertEqual(a, before, "the radio's list is older")
        a.learn(s(250, hops: nil, snr: nil, at: nil, name: "C")); XCTAssertEqual(a.name, "C"); XCTAssertEqual(a.heard, before.heard)
    }

    /// Bytes come in any portions, and some radios print other things in between.
    func testMessagesAreFoundAmongOtherBytes() {
        let a = DemoMesh.hello, b: [UInt8] = [10], noise = Data("ets Jul 29 2019 > rst:0x1 >>\r\n".utf8)
        let all = noise + MeshCore.Frames.wrap(a, ">") + noise + MeshCore.Frames.wrap(b, ">") + MeshCore.Frames.wrap(a, ">")
        for size in [1, 2, 3, 7, 64, 1_000] {
            var f = MeshCore.Frames(), out: [[UInt8]] = []
            for i in stride(from: 0, to: all.count, by: size) { out += f.add(all[i..<min(i + size, all.count)]) }
            XCTAssertEqual(out, [a, b, a], "in portions of \(size)")
        }
    }

    func testAnythingCanArriveWithoutHarm() {
        var random = SystemRandomNumberGenerator()
        let t = started(), n = node("Rain"), whole = [DemoMesh.hello, DemoMesh.about, DemoMesh.channel(1), DemoMesh.contact(n, at: t0), DemoMesh.said("x", by: "y", on: 0, at: t0), DemoMesh.told("x", by: n, for: n, at: t0), DemoMesh.heard(DemoMesh.announcement(n, at: t0), n)]
        for f in whole { for k in 1..<f.count { t.hear(Array(f.prefix(k)), at: t0) } }
        for code in UInt8.min...UInt8.max { for _ in 0..<40 { t.hear([code] + (0..<Int.random(in: 0...170)).map { _ in UInt8.random(in: .min ... .max, using: &random) }, at: t0) } }
        for _ in 0..<3_000 { _ = MeshCore.Packet((0..<Int.random(in: 0...200)).map { _ in UInt8.random(in: .min ... .max, using: &random) })?.station }
    }

    func testARadioThatDoesntAnswerIsAskedAgain() {
        let t = Talk()
        t.answers = false
        func wait(_ s: ClosedRange<Int>) { for k in s { t.session.tick(at: t0.addingTimeInterval(Double(k))); t.go(at: t0.addingTimeInterval(Double(k))) } }
        t.session.begin(at: t0); t.go(at: t0)
        wait(1...5); XCTAssertEqual(t.silences, 0, "it may be starting")
        wait(6...30); XCTAssertEqual(t.silences, 1); XCTAssertEqual(Set(t.asked.map { $0[0] }), [1]); XCTAssertEqual(t.asked.count, 11, "every three seconds")
        t.answers = true
        wait(31...40); XCTAssertTrue(t.isListening)
        // Later it goes away without being unplugged, and comes back.
        t.answers = false; wait(41...140); XCTAssertEqual(t.silences, 3)
        t.answers = true; t.events = []; wait(141...150); XCTAssertTrue(t.isListening)
    }

    func testTheDiaryMentionsWhoeverWritesOnceInAWhile() {
        var d = Diary()
        func say(_ from: String, _ to: String?, _ s: Double, now: Double? = nil) { d.heard([Message(time: t0.addingTimeInterval(s), hz: 869_618_000, kind: .mesh, from: from, to: to, text: "Still no ship")], from: nil, at: t0.addingTimeInterval(now ?? s)) }
        say("Robinson", "Public", 0); say("Robinson", "Public", 60); say("Friday", nil, 70)
        XCTAssertEqual(d.entries.map(\.text), ["On MeshCore, Friday writes to your radio", "On MeshCore, Robinson writes on Public"])
        XCTAssertEqual(d.entries[0].details, "“Still no ship”"); XCTAssertEqual(d.entries[0].about, "MeshCore Friday")
        say("Saturday", "Public", 100, now: 5_000); XCTAssertEqual(d.entries.count, 2, "it waited in the radio for too long to be news")
    }

    // MARK: Through a port

    #if !os(Windows)        // it has no such terminals
    /// A pair of connected terminals stands in for the cable, so everything up to the port itself is the real thing.
    func testARadioAtASerialPortIsListenedTo() throws {
        var there: Int32 = 0, here: Int32 = 0, name = [CChar](repeating: 0, count: 128)
        XCTAssertEqual(openpty(&there, &here, &name, nil, nil), 0)
        let path = String(cString: name), radio = DemoMesh(), box = DispatchQueue(label: "radio")
        _ = radio.put(DemoMesh.said("Ship!", by: "Robinson", on: 1, at: Date()))
        var bytes: [UInt8] = []
        let source = DispatchSource.makeReadSource(fileDescriptor: there, queue: box)
        func say(_ f: [UInt8]) { let d = Array(MeshCore.Frames.wrap(f, ">")); XCTAssertEqual(write(there, d, d.count), d.count) }
        source.setEventHandler {
            var b = [UInt8](repeating: 0, count: 512)
            let n = read(there, &b, b.count)
            if n > 0 { bytes += b[..<n] }
            while bytes.count >= 3, bytes.count >= 3 + Int(bytes[1]) { radio.answers(Array(bytes[3..<3 + Int(bytes[1])]), at: Date()).forEach(say); bytes.removeFirst(3 + Int(bytes[1])) }
        }
        source.resume()
        let listening = expectation(description: "listening"), message = expectation(description: "message"), station = expectation(description: "station"), unplugged = expectation(description: "unplugged")
        let link = MeshLink({ q, received, ended in try SerialLink(path: path, queue: q, received: received, ended: ended) }, tell: { e in
            switch e {
            case .listening: listening.fulfill()
            case .message(let m, _): XCTAssertEqual(m.to, "#boats"); message.fulfill()
            case .heard(let s): XCTAssertEqual(s.name, "Robinson"); station.fulfill()
            default: break
            }
        }, ended: { XCTAssertNil($0); unplugged.fulfill() })
        wait(for: [listening, message], timeout: 10)
        let n = node("Robinson")
        box.sync { say(DemoMesh.heard(DemoMesh.announcement(n, at: Date()), n)) }
        wait(for: [station], timeout: 10)
        close(here); box.sync { source.cancel() }; close(there)
        wait(for: [unplugged], timeout: 10)
        link.close()
    }
    #endif

    func testAPortThatIsntThereSaysSo() {
        let failed = expectation(description: "failed")
        let link = MeshLink({ q, received, ended in try SerialLink(path: "/dev/cu.nothing-here", queue: q, received: received, ended: ended) }, tell: { _ in XCTFail() }, ended: { XCTAssertEqual($0?.hasPrefix("It can’t be opened"), true); failed.fulfill() })
        wait(for: [failed], timeout: 10); link.close()
        _ = SerialDevice.connected      // whatever is plugged in, nothing is opened
    }

    func testTheDemosRadioTalksByItself() {
        let listening = expectation(description: "listening"), station = expectation(description: "station")
        station.assertForOverFulfill = false
        var waited: [String] = []
        let link = MeshLink({ q, received, _ in DemoMesh(queue: q, received: received) }, tell: { e in
            switch e {
            case .listening: listening.fulfill()
            case .heard: station.fulfill()
            case .message(let m, true): waited.append(m.from ?? "")
            default: break
            }
        }, ended: { _ in XCTFail() })
        wait(for: [listening, station], timeout: 15, enforceOrder: true)
        XCTAssertEqual(waited, ["Robinson", "Robinson", "Robinson"])
        link.close()
    }
}
