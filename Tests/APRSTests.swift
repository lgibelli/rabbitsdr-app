import XCTest

final class APRSTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func read(_ info: String, to: String = "APRS", from: String = "Q1ABC-9", after seconds: Double = 0) -> Message? { read(Array(info.utf8), to: to, from: from, after: seconds) }
    @nonobjc private func read(_ info: [UInt8], to: String = "APRS", from: String = "Q1ABC-9", after seconds: Double = 0) -> Message? {
        Packet.message(Packet.frame(from: from, to: to, info: "").dropLast(2) + Data(info), hz: 144_800_000, time: t0 + seconds)
    }

    func testAPlaceIsEnough() {
        // Nobody relayed it, it isn't moving, and it has nothing to say.
        for m in [read("!4903.50N/07201.75W-"), read("!/5L!!<*e7>7P["), read([0x60, 0x28, 0x5F, 0x66, 0x1C, 0x1C, 0x1C] + Array(">/".utf8), to: "S32U6T")] {
            XCTAssertNotNil(m?.latitude); XCTAssertEqual(m?.text, "Position"); XCTAssertEqual(m?.from, "Q1ABC-9"); XCTAssertNil(m?.thing)
        }
    }
    func testObjectsAreSomewhereElse() {
        let own = read("!4903.50N/07201.75W-Home")!, object = read(";FIELDDAY *092345z5030.00N/00830.00E-Come and see", after: 60)!
        XCTAssertEqual(object.thing, "FIELDDAY"); XCTAssertEqual(object.text, "Object FIELDDAY: Come and see"); XCTAssertEqual(object.latitude ?? 0, 50.5, accuracy: 1e-6)
        var t = Traffic([object, own])
        XCTAssertEqual(t.stations["Q1ABC-9"]?.latitude ?? 0, 49.0583, accuracy: 1e-3); XCTAssertEqual(t.stations["FIELDDAY"]?.latitude ?? 0, 50.5, accuracy: 1e-6)
        // Once it's over, only the sender is left.
        let gone = read(";FIELDDAY _102345z5030.00N/00830.00E-", after: 120)!
        XCTAssertEqual(gone.text, "Object FIELDDAY is gone"); XCTAssertNil(gone.latitude)
        t = Traffic([gone, object, own])
        XCTAssertEqual(Set(t.stations.keys), ["Q1ABC-9"])
        // An item is an object with a shorter name.
        let item = read(")AID #2!4903.50N/07201.75WA")
        XCTAssertEqual(item?.thing, "AID #2"); XCTAssertEqual(item?.text, "Object AID #2"); XCTAssertNotNil(item?.latitude)
    }
    func testAGatewayIsNotTheSender() {
        let m = read("}Q9XYZ-7>APRS,TCPIP,Q1ABC*:!4903.50N/07201.75W-Hi")
        XCTAssertEqual(m?.from, "Q9XYZ-7"); XCTAssertEqual(m?.text, "Hi, via the gateway Q1ABC-9"); XCTAssertNotNil(m?.latitude)
        let said = read("}Q9XYZ>APRS,TCPIP,Q1ABC*::Q2DEF    :hello{12")
        XCTAssertEqual(said?.from, "Q9XYZ"); XCTAssertEqual(said?.to, "Q2DEF"); XCTAssertEqual(said?.text, "To Q2DEF: hello, via the gateway Q1ABC-9")
        XCTAssertNotNil(read("}}}}}}}")); XCTAssertNil(read("}no call>x:!4903.50N/07201.75W-")?.latitude)
    }
    func testWordsAreNoPlace() {
        for s in ["Winlink!www.example.com 145.675", "!49-1e99N/072-1e99W-", "!/{{{{{{{{>7P[", "!9959.99N/18959.99W-"] { XCTAssertNil(read(s)?.latitude, s) }
        XCTAssertEqual(read("Digi 1!4903.50N/07201.75W#")?.latitude ?? 0, 49.0583, accuracy: 1e-3, "written out, it counts also after other text")
    }
    func testAccentsStayAsTheyWere() {
        XCTAssertEqual(read("!4903.50N/07201.75W-Zürich 73")?.text, "Zürich 73")
        XCTAssertEqual(read(Array("!4903.50N/07201.75W-Z".utf8) + [0xFC] + Array("rich".utf8))?.text, "Zürich", "as older programs write it")
    }
    func testMessagesGoFromOneToTheOther() {
        let a = read("!4903.50N/07201.75W-")!, b = read("!5030.00N/00830.00E-", from: "Q2DEF")!, m = read(":Q2DEF    :hello{12", after: 90)!
        XCTAssertEqual(m.to, "Q2DEF"); XCTAssertEqual(m.text, "To Q2DEF: hello")
        let t = Traffic([m, b, a])
        XCTAssertEqual(t.links.map(\.id), ["Q1ABC-9 Q2DEF"])
        XCTAssertEqual(t.flights([m]).first, .init(id: m.id, from: "Q1ABC-9", to: "Q2DEF", text: "hello"))
        XCTAssertEqual(read(":Q2DEF    :ack12")?.text, "To Q2DEF: message 12 received")
        let all = read(":BLN1     :Meeting at 8")
        XCTAssertEqual(all?.text, "To everybody: Meeting at 8"); XCTAssertNil(all?.to)
        XCTAssertNil(read(":Q1ABC-9  :PARM.Volts,Temp")?.to, "a station explains its telemetry to itself")
    }
    func testWeatherWithoutAPlaceAndGPSSentences() {
        XCTAssertEqual(read("_10090556c220s004g005t077r000p000P000h50b09900")?.text, "Weather: 25 °C, 50 % humidity, 990 hPa, wind 6 km/h from 220°")
        XCTAssertEqual(read("!4903.50N/07201.75W_220/004g005t077r000p000P000h50b09900wRSW")?.text, "Weather: 25 °C, 50 % humidity, 990 hPa, wind 6 km/h from 220°")
        let g = read("$GPGGA,123519,4807.038,N,01131.000,E,1,08,0.9,545.4,M,46.9,M,,*47")
        XCTAssertEqual(g?.kind, .aprs); XCTAssertEqual(g?.latitude ?? 0, 48.1173, accuracy: 1e-4)
        XCTAssertNil(read("$GPGGA,123519,4807.038,N,01131.000,E,1,08,0.9,545.4,M,46.9,M,,*48")?.latitude, "its checksum is wrong")
    }
    func testMicESaysHowHigh() {
        let m = read("`(_fn\"Oj/]\"4T}", to: "S32U6T")
        XCTAssertEqual(m?.text, "37 km/h, heading 251°, 61 m above sea level"); XCTAssertEqual(m?.latitude ?? 0, 33.4273, accuracy: 1e-3)
    }

    /// The same report directly and through two relays, a second apart, is one message. Half a minute later it's a new one.
    func testRelaysDoNotMultiply() {
        var got: [Message] = [], at = t0
        let p = Packet(hz: 144_800_000) { if case .message(let m) = $0 { got.append(m) } }
        func hear(_ via: [String]) {
            var f = Data(Packet.frame(from: "Q1ABC-9", to: "APRS", via: via, info: "!4903.50N/07201.75W-Test").dropLast(2))
            for k in via.indices { f[14 + 7 * k + 6] |= 0x80 }
            let c = ~crc16(f, start: 0xFFFF), x = [Float](repeating: 0, count: 4_800) + Packet.sound(f + [UInt8(c & 255), UInt8(c >> 8)]) + [Float](repeating: 0, count: 9_600)
            for i in stride(from: 0, to: x.count - 479, by: 480) { p.feed(Array(x[i..<(i + 480)]), at: at); at += 0.01 }
        }
        for via in [[], ["RELAY1"], ["RELAY1", "RELAY2"]] { hear(via) }
        XCTAssertEqual(got.map(\.text), ["Test"])
        at += 40; hear(["RELAY1"])
        XCTAssertEqual(got.map(\.text), ["Test", "Test, via RELAY1"])
    }
    func testBothSidesOfTheOceanAreKnown() {
        XCTAssertEqual([144_390_000.0, 144_800_000].map { BandPlan.landmark(near: $0)?.name.contains("APRS") }, [true, true])
    }
}
