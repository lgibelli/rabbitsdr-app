import XCTest

final class DiaryTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_780_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    /// Numbers look the way they do everywhere on this Mac.
    private func n(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(1))) }
    private let berlin = Globe("52.5, 13.4")!

    func testAThermometerIsMentionedWhenItChanges() {
        var d = Diary()
        func say(_ t: Double, _ s: Double) { d.heard(Reading(model: "Nexus type", id: 142, channel: 1, temperature: t, humidity: 46), snr: 20, hz: 433.92e6, at: at(s)) }
        say(21.3, 0); say(21.3, 50); say(21.4, 100); say(21.5, 150)
        XCTAssertEqual(d.entries.map(\.text), ["A thermometer (Nexus type) measured \(n(21.3)) °C"])
        XCTAssertEqual(d.entries[0].details, "46 % humidity, channel 1, ID 142")
        say(21.6, 200)      // a slow change counts too
        XCTAssertEqual(d.entries[0].text, "The thermometer (Nexus type) measures \(n(21.6)) °C, up from \(n(21.3)) °C")
        say(21.6, 2_000); XCTAssertEqual(d.entries.count, 2)
        say(21.6, 3_900)
        XCTAssertEqual(d.entries[0].text, "The thermometer (Nexus type) still measures \(n(21.6)) °C")
        say(-2.0, 4_000)
        XCTAssertEqual(d.entries[0].text, "The thermometer (Nexus type) measures \(n(-2.0)) °C, down from \(n(21.6)) °C")
        say(-2.0, 40_000)
        XCTAssertEqual(d.entries[0].text, "A thermometer (Nexus type) measured \(n(-2.0)) °C")
    }

    func testAPlaneGetsOneLineThatIsCompletedWhileItSaysMore() {
        var d = Diary(), c = Craft(id: "F0D001", kind: .plane)
        c.messages = 2; c.lastSeen = t0; c.height = 10_973
        d.heard([c], at: t0)
        XCTAssertTrue(d.entries.isEmpty, "it may say where it is in a moment")
        c.lastSeen = at(5); d.heard([c], at: at(5))
        XCTAssertEqual(d.entries.map(\.text), ["A plane is flying \(10_973.formatted()) m high"])
        c.latitude = 52.5; c.longitude = 14.4; c.speed = 785; c.course = 45; c.name = "DEMO1"; c.type = "Airliner"; c.lastSeen = at(7)
        d.heard([c], at: at(7))
        XCTAssertEqual(d.entries.map { $0.text(from: berlin) }, ["The plane DEMO1 is flying 68 km from you, to the east, \(10_973.formatted()) m high, at 785 km/h towards the north-east"])
        XCTAssertEqual(d.entries[0].details, "Airliner, number F0D001")
        XCTAssertEqual(d.entries[0].links.map(\.name), ["Flightradar24", "ADS-B Exchange"])
        c.lastSeen = at(600); c.longitude = 15; d.heard([c], at: at(600))
        XCTAssertEqual(d.entries.count, 1)
        c.lastSeen = at(4_000); c.climb = -8; d.heard([c], at: at(4_000))
        XCTAssertEqual(d.entries.count, 2)
        XCTAssertEqual(d.entries[0].text(from: nil), "The plane DEMO1 is descending \(10_973.formatted()) m high, at 785 km/h towards the north-east")
    }

    func testShipsSayWhatTheyDo() {
        func line(_ how: (inout Craft) -> Void) -> String? {
            var d = Diary(), c = Craft(id: "200000002", kind: .ship)
            c.messages = 2; c.lastSeen = t0; c.name = "SINE WAVE"; c.latitude = 52.5; c.longitude = 13.5; how(&c)
            d.heard([c], at: t0)
            return d.entries.first?.text(from: berlin)
        }
        XCTAssertEqual(line { $0.speed = 20; $0.course = 90; $0.destination = "THE OTHER SIDE" }, "The ship SINE WAVE is under way \(n(6.8)) km from you, to the east, at \(n(10.8)) knots towards the east, going to THE OTHER SIDE")
        XCTAssertEqual(line { $0.speed = 0; $0.doing = "Moored"; $0.destination = "NOWHERE" }, "The ship SINE WAVE is moored \(n(6.8)) km from you, to the east")
        XCTAssertEqual(line { $0.speed = 0 }, "The ship SINE WAVE lies still \(n(6.8)) km from you, to the east")
        XCTAssertEqual(line { $0.kind = .mark; $0.name = "DEMO BUOY" }, "A buoy or a station on land, DEMO BUOY, says where it is: \(n(6.8)) km from you, to the east")
    }

    private func ft8(_ text: String, _ s: Double = 0, snr: Float = -10) -> Message { Message(time: at(s), hz: 14.075e6, kind: .ft8, text: text, snr: snr) }

    func testOfASlotTheFarthestNewStationsAreTold() {
        var d = Diary()
        d.heard([ft8("CQ DL1ABC JO62"), ft8("CQ JA1ABC PM95"), ft8("CQ DX VK3ABC QF22"), ft8("IK2ABC W1ABC FN42"), ft8("CQ F5ABC JN18")], from: berlin, at: t0)
        XCTAssertEqual(d.entries.map(\.about), ["VK3ABC", "JA1ABC", "W1ABC"])
        XCTAssertEqual(d.entries[0].text, "On FT8, VK3ABC from Australia calls distant stations")
        XCTAssertEqual(d.entries[2].text, "On FT8, W1ABC from the United States answers IK2ABC")
        XCTAssertTrue(d.entries[1].details(from: berlin)!.hasPrefix("Locator PM95, about "), d.entries[1].details(from: berlin)!)
        // The ones left out have another chance, those told don't.
        d.heard([ft8("VK3ABC JA1ABC -12", 15), ft8("DL1ABC F5ABC R-07", 15), ft8("TNX FER QSO", 15)], from: berlin, at: at(15))
        XCTAssertEqual(d.entries.count, 4)
        XCTAssertEqual(d.entries[0].text, "On FT8, F5ABC from France confirms; hears DL1ABC at -07 dB")
        XCTAssertTrue(d.entries[0].details!.hasPrefix("Locator JN18"), "it said so fifteen seconds earlier")
    }

    func testJS8MessagesAreQuoted() {
        var d = Diary()
        d.heard([Message(time: t0, hz: 7.0793e6, kind: .js8, from: "K1ABC", to: "W1XYZ", text: "W1XYZ HELLO THERE", snr: -12)], from: berlin, at: t0)
        XCTAssertEqual(d.entries[0].text, "On JS8, K1ABC from the United States writes to W1XYZ")
        XCTAssertEqual(d.entries[0].details(from: berlin), "“W1XYZ HELLO THERE”")
        d.heard([Message(time: t0, hz: 7.0793e6, kind: .js8, from: "DL1ABC", text: "CQ CQ CQ JO62", snr: -12)], from: berlin, at: t0)
        XCTAssertEqual(d.entries[0].text, "On JS8, DL1ABC from Germany calls anyone")
        XCTAssertTrue(d.entries[0].details(from: berlin)!.hasPrefix("Locator JO62, about "))
    }

    func testOtherMessages() {
        var d = Diary()
        d.heard([Message(time: t0, hz: 14.0971e6, kind: .wspr, text: "VK3ABC QF22 23", snr: -24)], from: berlin, at: t0)
        XCTAssertEqual(d.entries[0].text, "On WSPR, VK3ABC from Australia sends with 200 milliwatts"); XCTAssertTrue(d.entries[0].details(from: berlin)!.hasPrefix("Locator QF22, about "))
        d.heard([Message(time: t0, hz: 144.8e6, kind: .aprs, from: "OE5XYZ-9", text: "on the way", latitude: 48.3, longitude: 14.3)], from: berlin, at: t0)
        XCTAssertTrue(d.entries[0].text == "On packet radio, OE5XYZ-9 from Austria says where it is" && d.entries[0].details(from: berlin)!.hasSuffix("to the south. on the way"), "\(d.entries[0])")
        d.heard([Message(time: t0, hz: 518e3, kind: .navtex, from: "XB01", text: "GALE WARNING\nNOWHERE")], from: berlin, at: t0)
        XCTAssertEqual(d.entries[0].text, "Ships were told: Weather warning, from transmitter X")
        XCTAssertEqual(d.entries[0].details, "GALE WARNING  NOWHERE")
    }

    func testDistancesCountFromWhereTheUserIsNow() throws {
        let here = Globe(latitude: 52.5, longitude: 13.4, name: "Berlin"), there = Globe(latitude: 53.55, longitude: 10, name: "Hamburg")
        var d = Diary()
        d.heard([ft8("CQ JA1ABC PM95")], from: here, at: t0)
        let e = d.entries[0]
        XCTAssertTrue(e.details(from: here)!.hasPrefix("Locator PM95, about ") && e.details(from: here)!.contains(" km from Berlin, to the "), e.details(from: here)!)
        XCTAssertTrue(e.details(from: there)!.contains(" km from Hamburg, to the "), "the place was changed in Settings")
        XCTAssertEqual(e.details(from: nil), "Locator PM95", "nowhere to count from")
        // Saved by an earlier version, with the distance written in.
        let old = """
        [{"id":"\(UUID())","time":0,"kind":"message","text":"On FT8, DL1ABC from Germany calls everybody","details":"Locator JO62, about 1.234 km from Oldtown, to the south-west","hz":7074000,"snr":-10,"about":"DL1ABC","links":[]},
         {"id":"\(UUID())","time":1,"kind":"plane","text":"The plane DEMO1 is flying 68 km from Oldtown, to the east, at 785 km/h","hz":1090000000,"about":"F0D001","links":[]}]
        """
        let saved = Diary(try JSONDecoder().decode([Diary.Entry].self, from: Data(old.utf8))).entries
        let ft8 = try XCTUnwrap(saved.first { $0.kind == .message }?.details(from: there))
        XCTAssertTrue(ft8.hasPrefix("Locator JO62, about ") && ft8.contains(" km from Hamburg, to the ") && !ft8.contains("Oldtown"), "the locator gives the place back: \(ft8)")
        XCTAssertEqual(saved.first { $0.kind == .plane }?.text(from: there), "The plane DEMO1 is flying at 785 km/h", "where it was isn't known any more")
    }

    private func signal(_ hz: Double, _ mode: Mode, _ c: Category, station: String? = nil, text: String? = nil, name: String = "") -> Signal {
        var s = Signal(id: "\(Int(hz / 100))-\(mode.rawValue)", hz: hz, mode: mode, name: name, band: "", category: c, snr: 20, firstSeen: t0, lastSeen: t0)
        s.station = station; s.text = text
        return s
    }

    func testStationsAndBeaconsAreToldOnce() {
        var d = Diary()
        let list = AircraftBeacons("DMO\tVOR-DME\t113400\t52.5\t14.4\tDE\tDemoville")
        let all = [signal(88.5e6, .wfm, .radio, station: "DEMO ONE", text: "Made up"), signal(91.2e6, .wfm, .radio), signal(113.4e6, .am, .beacon, station: "DMO"), signal(114e6, .am, .beacon, station: "QQQ"),
                   signal(14.03e6, .cw, .ham, text: "CQ CQ DE DEMO"), signal(9.996e6, .cw, .beacon, name: "RWM"), signal(23_400, .cw, .other), signal(77_500, .cw, .beacon)]
        d.heard(all, at: at(1), list: list); d.heard(all, at: at(20), list: list)
        let texts = d.entries.map { $0.text(from: berlin) }
        XCTAssertEqual(texts.count, 5, "\(texts)")
        XCTAssertTrue(texts.contains("The radio station DEMO ONE came in"))
        XCTAssertTrue(texts.contains("The aircraft beacon DMO was received: Demoville, Germany, 68 km from you, to the east"), "\(texts)")
        XCTAssertTrue(texts.contains("The aircraft beacon QQQ was received"))
        XCTAssertTrue(texts.contains("Somebody sends Morse code: CQ CQ DE DEMO"))
        XCTAssertTrue(texts.contains { $0.hasPrefix("The time signal RWM was received: Moscow, Russia, 1") })
        // Not seen for a while, so it isn't news now.
        var e = Diary(); e.heard(all, at: at(300), list: list)
        XCTAssertTrue(e.entries.isEmpty)
    }

    func testDeletingARecordingTakesItsWordsAway() {
        var d = Diary(), r = Recording(kind: .chatter, hz: 145.5e6, mode: .nfm, name: "2 m", station: nil, band: "2 m", category: .ham, start: t0.addingTimeInterval(-60), seconds: 40, snr: 20)
        d.heard([r], at: t0)
        XCTAssertEqual(d.entries.count, 1)
        let version = d.version
        d.forget(UUID()); XCTAssertEqual(d.version, version)
        d.forget(r.id); XCTAssertTrue(d.entries.isEmpty); XCTAssertGreaterThan(d.version, version)
        // Neither the same recording nor its words, written down only now, bring it back.
        r.seconds = 41
        d.heard([r], at: t0.addingTimeInterval(5)); XCTAssertTrue(d.entries.isEmpty)
    }
    func testClocksAndInternationalBeacons() {
        var d = Diary()
        d.heardClock(t0, signal(77_500, .cw, .beacon), at: t0); d.heardClock(at(60), signal(77_500, .cw, .beacon), at: at(60))
        XCTAssertEqual(d.entries.count, 1)
        XCTAssertTrue(d.entries[0].text.hasPrefix("The clock DCF77 sent the time, "), d.entries[0].text)
        XCTAssertTrue(d.entries[0].text(from: berlin).contains("Mainflingen near Frankfurt, Germany, 4"), d.entries[0].text(from: berlin))
        d.heard("OH2B", .init(at: t0, hz: 14.1e6, snr: 12, dashes: 3), at: t0)
        d.heard("OH2B", .init(at: t0, hz: 18.11e6, snr: 12, dashes: 3), at: at(600))
        XCTAssertEqual(d.entries.count, 2)
        XCTAssertEqual(d.entries.first { $0.about == "OH2B" }?.details, "3 of its 4 dashes got through, so 1 watt is enough")
    }

    func testAConversationIsToldWhenItIsOverAndItsWordsFollow() {
        var d = Diary(), r = Recording(kind: .chatter, hz: 124.35e6, mode: .am, name: "Airband", band: "Airband", category: .aircraft, start: t0, seconds: 34, snr: 18)
        d.heard([r], at: at(40))
        XCTAssertEqual(d.entries.map(\.text), ["Airband: somebody talked for 34 seconds"]); XCTAssertNil(d.entries[0].details)
        r.words = Transcript(text: "Good morning", confidence: 0.9)
        let v = d.version
        d.heard([r], at: at(60)); XCTAssertEqual(d.entries.map(\.details), ["“Good morning”"]); XCTAssertGreaterThan(d.version, v)
        d.heard([r], at: at(90)); XCTAssertEqual(d.version, v + 1, "nothing new")
        var old = r; old.id = UUID(); d.heard([old], at: at(5_000)); XCTAssertEqual(d.entries.count, 1)
        XCTAssertEqual(Diary.duration(1), "1 second"); XCTAssertEqual(Diary.duration(130), "2 minutes")
    }

    func testEverythingButCarsIsKept() throws {
        var d = Diary(), c = Craft(id: "F0D001", kind: .plane)
        c.messages = 2; c.name = "DEMO1"; c.latitude = 52.5; c.longitude = 14.4; c.lastSeen = t0
        d.heard([c], at: t0)
        d.heard(Tyre(make: "Toyota type", id: "de300000", pressure: 2.31, temperature: 14), snr: 20, at: t0)
        d.heard(Tyre(make: "Toyota type", id: "de301357", pressure: 1.8, temperature: 14), snr: 20, at: at(60))      // the same car
        d.heard(Reading(model: "Nexus type", id: 1, temperature: 5), snr: 20, hz: 433.92e6, at: t0)
        XCTAssertEqual(Set(d.entries.map(\.kind)), [.plane, .tyre, .thermometer]); XCTAssertEqual(d.entries.count, 3)
        XCTAssertFalse(d.entries.contains { ($0.text + ($0.details ?? "")).lowercased().contains("de30") }, "the number isn't shown")
        var s = Craft(id: "200000002", kind: .ship)
        s.messages = 2; s.name = "SINE WAVE"; s.latitude = 52.5; s.longitude = 13.5; s.lastSeen = t0
        d.heard([s], at: t0); XCTAssertTrue(d.entries.contains { $0.kind == .ship })
        let file = try JSONEncoder().encode(d.kept), text = String(decoding: file, as: UTF8.self), saved = try JSONDecoder().decode([Diary.Entry].self, from: file)
        for word in ["de30", "tyre", "car"] { XCTAssertFalse(text.lowercased().contains(word), word) }
        XCTAssertEqual(Set(saved.map(\.kind)), [.plane, .ship, .thermometer]); XCTAssertTrue(text.contains("DEMO1") && text.contains("SINE WAVE"))
        XCTAssertEqual(saved, d.kept, "nothing is lost on the way")
        // What was told before the app was closed isn't news after it.
        var again = Diary(saved)
        again.heard([signal(88.5e6, .wfm, .radio, station: "DEMO ONE")], at: at(10))
        XCTAssertEqual(again.entries.count, 4)
        again.heard([c], at: at(20)); XCTAssertEqual(again.entries.count, 4, "nor is the plane")
        again = Diary(again.entries); again.heard([signal(88.5e6, .wfm, .radio, station: "DEMO ONE")], at: at(50))
        XCTAssertEqual(again.entries.count, 4)
        d.tidy(days: 1, now: at(3_700)); XCTAssertEqual(Set(d.entries.map(\.kind)), [.plane, .ship, .thermometer])
        d.tidy(days: 1, now: at(90_000)); XCTAssertTrue(d.entries.isEmpty)
    }

    func testASignalKnowsWhenItsTextCame() throws {
        var s = Signal(id: "t", hz: 7_074_000, mode: .usb, name: "FT8", band: "", category: .digital, snr: 10, firstSeen: Date(timeIntervalSince1970: 0), lastSeen: Date(timeIntervalSince1970: 0))
        XCTAssertNil(s.said)
        s.text = "1 message: CQ Q1DEM JJ00"; let said = try XCTUnwrap(s.said); XCTAssertEqual(said.timeIntervalSinceNow, 0, accuracy: 5)
        s.learnText("1 message: CQ Q1DEM JJ00")
        s.lastSeen = Date(); s.snr = 3; XCTAssertEqual(s.said, said)
        XCTAssertEqual(try JSONDecoder().decode(Signal.self, from: JSONEncoder().encode(s)), s)
        s.text = nil; XCTAssertNil(s.said)
    }

    func testCallSignsTellTheCountry() {
        for (call, region) in [("IK2ABC", "IT"), ("DL1ABC", "DE"), ("W1AW", "US"), ("AB1CD", "US"), ("AP2ABC", "PK"), ("G4ABC", "GB"), ("2E0ABC", "GB"), ("HB9ABC", "CH"), ("HB0ABC", "LI"), ("3DA0RU", "SZ"), ("3D2AG", "FJ"), ("R3ABC", "RU"),
                               ("UT5ABC", "UA"), ("F/IK2ABC", "FR"), ("IK2ABC/P", "IT"), ("OE5XYZ-9", "AT"), ("BV2AB", "TW"), ("BA1AB", "CN"), ("9A1ABC", "HR"), ("OX3ABC", "GL"), ("S51ABC", "SI"), ("EA8ABC", "ES"), ("4U1UN", nil), ("Q1DEMO", nil), ("", nil)] {
            XCTAssertEqual(CallSign.region(call), region, call)
        }
        XCTAssertEqual(CallSign.country("G4ABC"), "the United Kingdom"); XCTAssertEqual(CallSign.country("IK2ABC"), "Italy")
    }

    func testTheReceiverDoesOnlyTheJobsItHas() {
        let lock = NSLock(), folder = URL.temporaryDirectory.appending(path: "DiaryTest")
        defer { try? FileManager.default.removeItem(at: folder) }
        var seen: [Scanner.Activity] = [], planes = Set<String>()
        let scanner = Scanner(source: DemoSource(), loops: LoopStore(folder: folder), skipFirstSweep: true, callbacks: .init(
            activity: { a, _ in lock.withLock { seen.append(a) } }, crafts: { c in lock.withLock { planes.formUnion(c.compactMap(\.name)) } }))
        func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
            let end = Date(timeIntervalSinceNow: seconds)
            while Date() < end { if lock.withLock(done) { return true }; Thread.sleep(forTimeInterval: 0.05) }
            return false
        }
        scanner.watchSatellites(false)
        scanner.share([.planes, .sweep])
        scanner.start(); defer { scanner.stop() }
        XCTAssertTrue(wait(20) { planes.contains("DEMO1") }, "\(seen)")
        XCTAssertEqual(seen.first, .turn(.planes))
        lock.withLock { seen = [] }
        scanner.share([.sweep])
        XCTAssertTrue(wait(5) { !seen.isEmpty }, "the turn ends at once")
        XCTAssertTrue(wait(12) { seen.count > 20 }, "a step takes 0.2 s, and more on a busy Mac")
        XCTAssertTrue(lock.withLock { seen.allSatisfy { Job.of($0) == .sweep } }, "\(seen)")
        scanner.share([])
        XCTAssertTrue(wait(5) { seen.last == .idle })
        lock.withLock { seen = [] }
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertTrue(lock.withLock { seen.allSatisfy { $0 == .idle } })
    }
}
