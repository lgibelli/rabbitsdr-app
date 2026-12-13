import XCTest

final class TrafficTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_163_200)
    private func ft8(_ text: String, ago: Double = 0, hz: Double = 14_075_000) -> Message { Message(time: now.addingTimeInterval(-ago), hz: hz, kind: .ft8, text: text, snr: -5) }

    func testLocatorsNameTheRightArea() {
        let berlin = Locator.area("JO62"), part = Locator.area("jo62qn")
        XCTAssertEqual(berlin?.south, 52); XCTAssertEqual(berlin?.west, 12); XCTAssertEqual(berlin?.width, 2)
        XCTAssertEqual(part?.south ?? 0, 52.5417, accuracy: 1e-3); XCTAssertEqual(part?.west ?? 0, 13.3333, accuracy: 1e-3)
        XCTAssertEqual(Locator.area("AA00")?.west, -180); XCTAssertEqual(Locator.area("RR99")?.south, 89)
        for wrong in ["RR73", "SA00", "J062", "JO6", "JO62ZZ", ""] { XCTAssertNil(Locator.area(wrong), wrong) }
    }
    func testWhoTalksToWhom() {
        func read(_ s: String) -> String? { ft8(s).exchange.map { "\($0.from)>\($0.to ?? "")>\($0.square ?? "")" } }
        XCTAssertEqual(read("CQ Q1ABC JJ00"), "Q1ABC>>JJ00")
        XCTAssertEqual(read("CQ DX Q1ABC JJ00"), "Q1ABC>>JJ00")
        XCTAssertEqual(read("CQ Q1ABC/P"), "Q1ABC/P>>")
        XCTAssertEqual(read("Q1ABC Q2XYZ JO62"), "Q2XYZ>Q1ABC>JO62")
        XCTAssertEqual(read("Q1ABC Q2XYZ R JO62"), "Q2XYZ>Q1ABC>JO62")
        XCTAssertEqual(read("Q1ABC Q2XYZ -07"), "Q2XYZ>Q1ABC>")
        XCTAssertEqual(read("Q1ABC Q2XYZ RR73"), "Q2XYZ>Q1ABC>")
        XCTAssertEqual(read("<Q1ABC/P> Q2XYZ 73"), "Q2XYZ>Q1ABC/P>")
        XCTAssertEqual(read("<...> Q2XYZ R-11"), "Q2XYZ>>")
        for free in ["TNX BOB 73 GL", "HELLO WORLD", "MERRY XMAS ALL"] { XCTAssertNil(read(free), free) }
    }
    func testExchangesAreDrawnOnceBothPlacesAreKnown() {
        let messages = [ft8("Q1ABC Q2XYZ RR73"), ft8("Q2XYZ Q1ABC R-03", ago: 15), ft8("Q1ABC Q3NIL -01", ago: 20), ft8("Q1ABC Q2XYZ JO62", ago: 30), ft8("CQ Q1ABC JJ00", ago: 4_000)]
        let t = Traffic(messages, since: now.addingTimeInterval(-3_600))
        XCTAssertEqual(Set(t.stations.keys), ["Q1ABC", "Q2XYZ"])
        XCTAssertEqual(t.links.map(\.id), ["Q1ABC Q2XYZ"])
        XCTAssertEqual(t.links.first?.messages, 3)
        XCTAssertEqual(t.links.first?.last, now)
        XCTAssertEqual(t.unplaced, 1)                                   // Q3NIL never said where it is
        XCTAssertEqual(t.stations["Q1ABC"]?.square, "JJ00")             // said before the hour shown
        XCTAssertEqual(t.partners(of: "Q2XYZ"), ["Q1ABC"])
        XCTAssertTrue(Traffic(messages, where: { $0.hz < 10e6 }).stations.isEmpty)
    }
    func testStationsOfOneSquareDoNotHideEachOther() {
        let a = Traffic.point("Q1ABC", in: "JO62")!, b = Traffic.point("Q2XYZ", in: "JO62")!
        XCTAssertTrue((52...53).contains(a.latitude) && (12...14).contains(a.longitude))
        XCTAssertGreaterThan(abs(a.latitude - b.latitude) + abs(a.longitude - b.longitude), 0.01)
        XCTAssertEqual(Traffic.point("Q1ABC", in: "JO62")!.latitude, a.latitude)
    }
    func testPacketStationsAreWhereTheySay() {
        var m = Message(time: now, hz: 144_800_000, kind: .aprs, from: "Q1ABC-9", text: ""); m.latitude = 49.06; m.longitude = -72.03
        XCTAssertEqual(Traffic([m]).stations["Q1ABC-9"]?.longitude, -72.03)
    }
}
