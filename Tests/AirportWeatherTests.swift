import XCTest

final class AirportWeatherTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    /// 17 December 2026, 10:25 UTC.
    private let morning = Date(timeIntervalSince1970: 1_797_503_100)

    private func meaning(_ r: AirportWeather, _ code: String) -> String? { r.groups.first { $0.code == code }?.meaning }

    func testAReportIsWrittenOutGroupByGroup() throws {
        let all = AirportWeather.find(in: "METAR EGLL 171020Z 24012G25KT 200V280 8000 -SHRA FEW012 BKN025CB 06/04 Q1009 TEMPO TSRA=", received: morning, zone: utc)
        let r = try XCTUnwrap(all.first)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(r.kind, .metar)
        XCTAssertEqual(r.airport, "EGLL")
        XCTAssertEqual(r.groups.map(\.code), ["METAR", "EGLL", "171020Z", "24012G25KT", "200V280", "8000", "-SHRA", "FEW012", "BKN025CB", "06/04", "Q1009", "TEMPO", "TSRA"])
        XCTAssertTrue(r.groups.allSatisfy(\.isRead), r.groups.filter { !$0.isRead }.map(\.code).joined(separator: " "))
        XCTAssertEqual(meaning(r, "EGLL"), "The airport, by its ICAO code. The first letters say where it is: United Kingdom")
        XCTAssertEqual(meaning(r, "171020Z"), "Measured at 10:20 UTC")
        XCTAssertEqual(meaning(r, "24012G25KT"), "Wind from 240°, south-west, at 12 knots (22 km/h), in gusts 25 knots (46 km/h)")
        XCTAssertEqual(meaning(r, "200V280"), "Its direction swings between 200° and 280°")
        XCTAssertEqual(meaning(r, "8000"), "One sees 8 km")
        XCTAssertEqual(meaning(r, "-SHRA"), "Light showers of rain")
        XCTAssertEqual(meaning(r, "FEW012"), "A few clouds, 1 or 2 eighths of the sky, 370 m (1,200 ft) above the airport")
        XCTAssertEqual(meaning(r, "BKN025CB"), "Broken clouds, 5 to 7 eighths of the sky, 760 m (2,500 ft) above the airport, storm clouds (cumulonimbus)")
        XCTAssertEqual(meaning(r, "06/04"), "Temperature 6 °C, dew point 4 °C. Air this cool would make dew or fog, so the humidity is 87 %")
        XCTAssertEqual(meaning(r, "TEMPO"), "Now and then in the next two hours, for less than an hour each time:")
        XCTAssertEqual(r.groups.first { $0.code == "TSRA" }?.inChange, true)
        XCTAssertEqual(meaning(r, "TSRA"), "A thunderstorm with rain")
        XCTAssertEqual(r.summary, "Weather at EGLL (United Kingdom): 6 °C, wind 22 km/h from the south-west, light showers of rain, broken clouds")
    }

    func testAForecastSaysWhatChangesAndWhen() throws {
        let text = "TAF EDDF 171100Z 1712/1818 24010KT 9999 SCT030 TX08/1714Z TEMPO 1714/1718 4000 SHRA BKN020CB BECMG 1800/1802 VRB03KT PROB30 1803/1807 0800 FG FM181000 27015KT CAVOK="
        let r = try XCTUnwrap(AirportWeather.find(in: text, received: morning, zone: utc).first)
        XCTAssertEqual(r.kind, .taf)
        XCTAssertTrue(r.groups.allSatisfy(\.isRead), r.groups.filter { !$0.isRead }.map(\.code).joined(separator: " "))
        XCTAssertEqual(meaning(r, "171100Z"), "Written at 11:00 UTC")
        XCTAssertEqual(meaning(r, "1712/1818"), "For the time from 12:00 to the 18th at 18:00 UTC")
        XCTAssertEqual(meaning(r, "TX08/1714Z"), "Highest temperature 8 °C, at 14:00 UTC")
        XCTAssertEqual(meaning(r, "TEMPO 1714/1718"), "Now and then from 14:00 to 18:00 UTC, for less than an hour each time:")
        XCTAssertEqual(meaning(r, "BECMG 1800/1802"), "Changing between the 18th at 00:00 and 02:00 UTC, to:")
        XCTAssertEqual(meaning(r, "PROB30 1803/1807"), "A 30 % chance, from the 18th at 03:00 to 07:00 UTC, of:")
        XCTAssertEqual(meaning(r, "FM181000"), "From the 18th at 10:00 UTC on, instead:")
        XCTAssertEqual(meaning(r, "VRB03KT"), "Wind from changing directions, at 3 knots (6 km/h)")
        XCTAssertEqual(meaning(r, "0800"), "One sees 800 m")
        XCTAssertEqual(r.groups.filter(\.isChange).map(\.code), ["TEMPO 1714/1718", "BECMG 1800/1802", "PROB30 1803/1807", "FM181000"])
        XCTAssertEqual(r.groups.filter(\.inChange).count, 8)
        XCTAssertEqual(r.summary, "Forecast for EDDF (Germany) until the 18th at 18:00 UTC: wind 19 km/h from the south-west, scattered clouds")
    }

    /// Airliners are sent reports without the word METAR, among other text.
    func testReportsAreFoundInsideOtherText() throws {
        let all = AirportWeather.find(in: "/WX REQ EDDF 171020Z 25008KT CAVOK 04/M02 Q1022 NOSIG LIRF 171020Z 20005KT 9999 FEW040 14/09 Q1018 NOSIG END OF MESSAGE", received: morning, zone: utc)
        XCTAssertEqual(all.map(\.airport), ["EDDF", "LIRF"])
        XCTAssertEqual(all.map(\.kind), [.metar, .metar])
        XCTAssertEqual(all[0].groups.last?.code, "NOSIG")
        XCTAssertEqual(all[1].groups.last?.code, "NOSIG", "what follows the last report isn't part of it")
        XCTAssertEqual(all[0].summary, "Weather at EDDF (Germany): 4 °C, wind 15 km/h from the west, clear")
        XCTAssertEqual(meaning(all[0], "04/M02"), "Temperature 4 °C, dew point -2 °C. Air this cool would make dew or fog, so the humidity is 65 %")
        XCTAssertEqual(meaning(all[1], "LIRF")?.hasSuffix("Italy"), true)
    }

    func testOrdinaryTextHasNoWeather() {
        for text in ["DEPARTURE DELAYED 20 MIN DUE ATC", "REQ GATE 171020Z PLS", "POS N5130 E01000 FL350 1020Z", "EGLL TO EDDF ETA 1130"] {
            XCTAssertEqual(AirportWeather.find(in: text, received: morning, zone: utc), [], text)
        }
    }

    /// What comes over the air can be garbled in any way, and must never stop the app.
    func testGarbledReportsDoNoHarm() throws {
        let r = try XCTUnwrap(AirportWeather.find(in: "KJFK 171051Z 31015KT 1/0SM M1/0SM 1 1/0SM 9/00SM SKC 05/M10 A3012", received: morning, zone: utc).first)
        XCTAssertFalse(r.groups.contains { $0.meaning.contains("inf") || $0.meaning.contains("nan") })
        for text in ["KJFK 171051Z 31015KT 99/0SM", "EGLL 999999Z 99999G999KT", "TAF EGLL 171100Z 3299/0000 FM999999", "EGLL 171020Z 24012KT R99/9999V9999FT 99/99 Q9999 A9999 W99/H999 TX99/9999Z"] {
            _ = AirportWeather.find(in: text, received: morning, zone: utc).map(\.summary)
        }
    }

    func testAmericanReportsInMilesAndInches() throws {
        let r = try XCTUnwrap(AirportWeather.find(in: "METAR KJFK 171051Z 31015G22KT 1 1/2SM -SN BR OVC008 M02/M04 A3012 RMK AO2 SLP199 T10221039", received: morning, zone: utc).first)
        XCTAssertEqual(meaning(r, "1 1/2SM"), "One sees 1 1/2 miles (2.4 km)")
        XCTAssertEqual(meaning(r, "-SN"), "Light snow")
        XCTAssertEqual(meaning(r, "BR"), "Mist")
        XCTAssertEqual(meaning(r, "OVC008"), "Overcast, the whole sky, 240 m (800 ft) above the airport")
        XCTAssertEqual(meaning(r, "A3012"), "Air pressure 30.12 inches of mercury (1020 hPa), worked out for sea level")
        XCTAssertEqual(r.groups.last?.code, "RMK AO2 SLP199 T10221039")
        XCTAssertEqual(r.country, "United States")
        let far = try XCTUnwrap(AirportWeather.find(in: "KJFK 171051Z 31015KT 10SM SKC 05/M10 A3012", received: morning, zone: utc).first)
        XCTAssertEqual(meaning(far, "10SM"), "One sees 10 miles (16 km)")
        let little = try XCTUnwrap(AirportWeather.find(in: "KJFK 171051Z 00000KT M1/4SM FG VV002 01/01 A3012", received: morning, zone: utc).first)
        XCTAssertEqual(meaning(little, "M1/4SM"), "One sees less than 1/4 mile (less than 402 m)")
        XCTAssertEqual(meaning(little, "00000KT"), "No wind")
        XCTAssertEqual(meaning(little, "VV002"), "The sky is hidden. Upwards one sees 60 m (200 ft)")
        XCTAssertEqual(little.summary, "Weather at KJFK (United States): 1 °C, no wind, fog, sky hidden")
    }

    func testRunwaysWeatherAndMachines() throws {
        let r = try XCTUnwrap(AirportWeather.find(in: "METAR LIRF 171020Z AUTO 36004KT 0300 R16L/0450V0700U R25/P2000N FZFG VCSH //// NCD M01/M01 Q1030 WS R16L=", received: morning, zone: utc).first)
        XCTAssertTrue(r.groups.allSatisfy(\.isRead), r.groups.filter { !$0.isRead }.map(\.code).joined(separator: " "))
        XCTAssertEqual(meaning(r, "AUTO"), "Made by a machine, without an observer")
        XCTAssertEqual(meaning(r, "R16L/0450V0700U"), "Along runway 16 left, the lights can be seen for between 450 m and 700 m, getting better")
        XCTAssertEqual(meaning(r, "R25/P2000N"), "Along runway 25, the lights can be seen for more than 2 km, not changing")
        XCTAssertEqual(meaning(r, "FZFG"), "Freezing fog")
        XCTAssertEqual(meaning(r, "VCSH"), "Showers nearby, 8 to 16 km away, but not at the airport")
        XCTAssertEqual(meaning(r, "////"), "Not measured")
        XCTAssertEqual(meaning(r, "WS R16L"), "Wind shear on runway 16 left: near the ground the wind changes suddenly")
        XCTAssertEqual(meaning(r, "M01/M01"), "Temperature -1 °C, dew point -1 °C. Air this cool would make dew or fog, so the humidity is 100 %")
        XCTAssertEqual(r.summary, "Weather at LIRF (Italy): -1 °C, wind 7 km/h from the north, visibility 300 m, freezing fog")
    }

    /// Only the day of the month is sent: it belongs to the month that puts it closest to when it arrived.
    func testTheDayBelongsToTheNearestMonth() throws {
        let newYear = Date(timeIntervalSince1970: 1_798_761_600 + 600)      // 1 January 2027, 00:10 UTC
        let r = try XCTUnwrap(AirportWeather.find(in: "EGLL 312350Z 24012KT 9999 FEW030 08/05 Q1015", received: newYear, zone: utc).first)
        XCTAssertEqual(meaning(r, "312350Z"), "Measured on the 31st at 23:50 UTC")
        let here = try XCTUnwrap(AirportWeather.find(in: "EGLL 171020Z 24012KT 9999 FEW030 08/05 Q1015", received: morning, zone: TimeZone(identifier: "Europe/Rome")!).first)
        XCTAssertTrue(meaning(here, "171020Z")?.hasPrefix("Measured at 10:20 UTC (") == true)
        XCTAssertTrue(meaning(here, "171020Z")?.hasSuffix(" here)") == true)
    }

    func testFiguresInWords() {
        XCTAssertEqual(AirportWeather.humidity(20, 20), 100)
        XCTAssertEqual(AirportWeather.humidity(25, 10), 39)
        XCTAssertEqual(AirportWeather.distance(9_000), "9 km")
        XCTAssertEqual(AirportWeather.distance(1_500), "1.5 km")
        XCTAssertEqual(AirportWeather.distance(3_000), "3 km")
        XCTAssertEqual(AirportWeather.distance(600), "600 m")
        XCTAssertEqual((0..<360).filter { $0 % 45 == 0 }.map(AirportWeather.compass), ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"])
        XCTAssertEqual(AirportWeather.compass(350), "north")
        XCTAssertEqual(AirportWeather.compass(337), "north-west")
        XCTAssertNil(AirportWeather.country(of: "QDEM"))
        XCTAssertEqual(AirportWeather.country(of: "UUEE"), "Russia")
        XCTAssertEqual(AirportWeather.country(of: "UKBB"), "Ukraine")
    }

    /// The whole way, from the antenna socket of the demo to the weather in words.
    func testTheDemoAirlinerIsSentTheWeather() {
        var got: [Message] = []
        let acars = ACARS(hz: 131_725_000) { if case .message(let m) = $0 { got.append(m) } }
        let d = Demodulator(mode: .am, offset: -100_000), up = Mixer(shift: 100_000, rate: Rate.radio), begin = 1_780_000_000.0
        for n in 0..<1_500 {
            var x = IQ(re: [Float](repeating: 0, count: Rate.block), im: [Float](repeating: 0, count: Rate.block))
            for (i, w) in DemoData.acars.block(at: begin + Double(n) / 100).enumerated() { x.re[i] = 0.01 * w.level + .random(in: -0.002...0.002); x.im[i] = .random(in: -0.002...0.002) }
            _ = d.process(up(x))
            acars.process(d, at: Date(timeIntervalSince1970: begin + Double(n) / 100))
        }
        let weather = got.flatMap(\.weather)
        XCTAssertEqual(Set(weather.map(\.kind)), [.metar, .taf], "\(got.map(\.text))")
        XCTAssertEqual(Set(weather.map(\.airport)), ["QDEM"])
        XCTAssertEqual(weather.flatMap(\.groups).filter { !$0.isRead }.map(\.code), [])
        XCTAssertTrue(got.allSatisfy { $0.from == "Q-DEMO" })
    }

    /// What an airliner is sent arrives through the ACARS decoder, and the list says what the weather is.
    func testWeatherSentToAnAirlinerIsRead() throws {
        var got: [Message] = []
        let a = ACARS(hz: 131_725_000) { if case .message(let m) = $0 { got.append(m) } }
        a.feed(ACARS.sound(plane: "Q-TEST", label: "RA", block: "A", text: "METAR EDDF 171020Z 25008KT CAVOK 04/M02 Q1022 NOSIG=") + [Float](repeating: 0, count: 2_000), at: morning)
        let m = try XCTUnwrap(got.first)
        XCTAssertEqual(m.weather.map(\.airport), ["EDDF"])
        XCTAssertTrue(m.meaning.hasPrefix("Weather at EDDF (Germany): 4 °C"), m.meaning)
    }
}
