import XCTest

/// The answers here are invented, in the shape that each service gives them.
final class PlaneFactsTests: XCTestCase {
    private func data(_ s: String) -> Data { Data(s.utf8) }

    private let both = """
        {"response":{"aircraft":{"type":"A320-214","icao_type":"A320","manufacturer":"Airbus Sas","mode_s":"ABC123","registration":"G-ABCD",
        "registered_owner_country_iso_name":"GB","registered_owner":"Example Airways","url_photo":null,"url_photo_thumbnail":null},
        "flightroute":{"callsign":"EXA12","airline":{"name":"Example Airways","icao":"EXA"},
        "origin":{"iata_code":"GVA","icao_code":"LSGG","municipality":"Geneva","name":"Geneva Cointrin International Airport"},
        "destination":{"iata_code":"","icao_code":"EGKK","municipality":"London","name":"London Gatwick Airport"}}}}
        """

    /// An overloaded service hasn't said that it doesn't know the plane.
    func testOnlyAnswersCount() {
        for s in [200, 404, 400] { XCTAssertTrue(PlaneFacts.isAnswer(s), "\(s)") }
        for s in [429, 500, 502, 503, 403, 408, 301] { XCTAssertFalse(PlaneFacts.isAnswer(s), "\(s)") }
    }
    func testAdsbdbGivesTheAircraftAndItsRoute() throws {
        let f = try XCTUnwrap(PlaneFacts.adsbdb(data(both)))
        XCTAssertEqual(f.registration, "G-ABCD")
        XCTAssertEqual(f.type, "Airbus A320-214")
        XCTAssertEqual(f.owner, "Example Airways")
        XCTAssertEqual(f.route?.line, "Example Airways, from Geneva (GVA) to London (EGKK)")
        XCTAssertEqual(f.sources, [.adsbdb, .routes])
    }

    func testAnUnknownPlaneGivesNothing() {
        XCTAssertNil(PlaneFacts.adsbdb(data(#"{"response":"unknown aircraft"}"#)))
        let onlyRoute = PlaneFacts.adsbdb(data(#"{"response":{"flightroute":{"callsign":"EXA12","airline":null,"origin":{"name":"Somewhere"},"destination":{"name":"Elsewhere","municipality":"Town"}}}}"#))
        XCTAssertEqual(onlyRoute?.route?.line, "From Somewhere to Town")
        XCTAssertEqual(onlyRoute?.sources, [.routes])
    }

    func testAdsbLolFillsOnlyWhatIsMissing() throws {
        var f = try XCTUnwrap(PlaneFacts.adsbdb(data(#"{"response":{"aircraft":{"registration":"G-ABCD","registered_owner":"Example Airways"}}}"#)))
        XCTAssertNil(f.type)
        let lol = try XCTUnwrap(PlaneFacts.adsbLol(data(#"{"ac":[{"hex":"000001","r":"X"},{"hex":"abc123","r":"G-OTHR","t":"A320"}],"total":2}"#), hex: "ABC123"))
        f.fill(from: lol)
        XCTAssertEqual(f.registration, "G-ABCD", "adsbdb's comes first")
        XCTAssertEqual(f.type, "A320")
        XCTAssertEqual(f.sources, [.adsbdb, .adsbLol])
        XCTAssertNil(PlaneFacts.adsbLol(data(#"{"ac":[]}"#), hex: "ABC123"))
    }

    func testAPhotoOfAnotherAircraftIsLeftOut() {
        let answer = data(#"{"photos":[{"id":"1","thumbnail":{"src":"https://t.example.net/1_t.jpg"},"thumbnail_large":{"src":"https://t.example.net/1_280.jpg"},"link":"https://www.planespotters.net/photo/1/g-abcd-example-airways-airbus-a320?utm_source=api","photographer":"A. Person"}]}"#)
        let p = PlaneFacts.planespotters(answer, registration: "G-ABCD")
        XCTAssertEqual(p?.picture.absoluteString, "https://t.example.net/1_280.jpg")
        XCTAssertEqual(p?.photographer, "A. Person")
        XCTAssertNil(PlaneFacts.planespotters(answer, registration: "D-EFGH"))
        XCTAssertNotNil(PlaneFacts.planespotters(answer, registration: nil))
        XCTAssertNil(PlaneFacts.planespotters(data(#"{"photos":[]}"#), registration: nil))
    }

    func testTypeNamesLoseTheCompany() {
        XCTAssertEqual(PlaneFacts.typeName(maker: "The Boeing Company", type: "737-8AS"), "Boeing 737-8AS")
        XCTAssertEqual(PlaneFacts.typeName(maker: "Embraer S A", type: "ERJ 190-100 STD"), "Embraer ERJ 190-100 STD")
        XCTAssertEqual(PlaneFacts.typeName(maker: "Airbus", type: "Airbus A321"), "Airbus A321")
        XCTAssertEqual(PlaneFacts.typeName(maker: nil, type: "A20N"), "A20N")
        XCTAssertNil(PlaneFacts.typeName(maker: "Airbus", type: nil))
    }

    func testOnlyRadioAmateursGetLookups() {
        XCTAssertEqual(CallSign.base("dl1abc-9"), "DL1ABC")
        XCTAssertEqual(CallSign.base("F/DL1ABC/P"), "DL1ABC")
        XCTAssertEqual(CallSign.base("W1AW"), "W1AW")
        for not in ["JO62QN", "JO62", "RR73", "CQ", "D-AIBC", "N12345", "<...>", ""] { XCTAssertNil(CallSign.base(not), not) }
        let l = CallSign.lookups("DL1ABC")
        XCTAssertEqual(l.map(\.name), ["QRZ.com", "PSK Reporter"])
        XCTAssertEqual(l.first?.url.absoluteString, "https://www.qrz.com/db/DL1ABC")
        XCTAssertTrue(l.last?.url.absoluteString.contains("callsign=DL1ABC") == true)
    }
}
