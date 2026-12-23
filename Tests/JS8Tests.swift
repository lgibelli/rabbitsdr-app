import XCTest

/// The expected tones and readings come from JS8Core, the MIT library of the JS8Call developers (see JS8Tables), run on
/// these frames. Call signs and texts are made up.
final class JS8Tests: XCTestCase {
    func testFramesBecomeTheTonesJS8CoreMakes() {
        let expected: [(JS8.Speed, Int, String, String)] = [
            (.normal, 3, "CQ-CQ-CQ-73-", "4256130601047160346346004765425501464256130143276143276143276070376343324256130"),
            (.normal, 3, "Vk64SVAY57aJ", "4256130046775126060077671041346754224256130375606043437124205074423332464256130"),
            (.normal, 1, "BvM064oJmiD0", "4256130010346736045313150520761512754256130137126000604622360541500164324256130"),
            (.fast, 4, "UBXVqTvqEMT+", "0623541320775677456601735772751161741502364361341376435716416263577455742506413"),
            (.fast, 6, "+nlpdUE33m1+", "0623541243020044444654763031252751521502364776157634736160303600177672502506413"),
            (.slow, 6, "-YxPnE0FSsx4", "0623541560514131142675613010272155131502364764273316116001734667304615662506413"),
            (.slow, 1, "Vk64SVAY57y0", "0623541430274504205354403677107616041502364375606043437124205077400123402506413"),
        ]
        for (speed, flags, frame, tones) in expected {
            XCTAssertEqual(JS8.tones(frame, flags: flags, speed: speed)?.map(String.init).joined(), tones, frame)
        }
        XCTAssertNil(JS8.tones("TOO SHORT", flags: 0, speed: .normal))
    }

    /// The damage is new on every run, and about one frame in 170 can't be repaired. It's left out then. A wrong one must never come out.
    func testDamagedFramesAreRepaired() {
        var random = SystemRandomNumberGenerator(), good = 0
        for _ in 0..<60 {
            let text = String((0..<12).map { _ in JS8Tables.frameAlphabet.randomElement(using: &random)! }), flags = Int.random(in: 0..<8)
            let payload = JS8.payload(text, flags: flags)!, sent = JS8.codeword(payload)
            // Sure of most bits, unsure of some, and wrong about a few.
            var llr = sent.map { Float($0 == 1 ? 4 : -4) }
            for i in (0..<174).shuffled().prefix(12) { llr[i] *= -0.5 }
            for i in (0..<174).shuffled().prefix(20) { llr[i] *= 0.1 }
            guard let repaired = JS8.repair(llr), let frame = JS8.frame(repaired) else { continue }
            XCTAssertEqual(repaired, payload); XCTAssertTrue(frame == (text, flags), "\(frame) instead of \(text)")
            good += 1
        }
        XCTAssertGreaterThanOrEqual(good, 56)
        XCTAssertNil(JS8.frame([UInt8](repeating: 0, count: 87)), "nothing at all isn't a frame")
    }

    func testTheChecksumBehindTextIsKermit() {
        XCTAssertEqual(JS8Text.kermit("123456789"), 0x2189)
        XCTAssertEqual(JS8Text.checked("THE NET MEETS TONIGHT AT EIGHT KZG"), "THE NET MEETS TONIGHT AT EIGHT")
        XCTAssertNil(JS8Text.checked("THE NET MEETS TONIGHT AT NINE KZG"))
    }

    func testTheDictionaryIsComplete() throws {
        let words = try XCTUnwrap(JS8Words.shared)
        XCTAssertEqual(words.count, 262_144)
        XCTAssertEqual([0, 1, 2, 262_142, 262_143].compactMap(words.word), ["E", "T", "A", "UWED", "R"])
        XCTAssertNil(words.word(262_144))
    }

    /// As JS8Core's tool prints them: speed, frame, flags, what it reads.
    private let read = """
        A	2URtg4DOPiD0	3	HB|K1ABC|FN42|CQ|0
        A	2URtg4DOPiD1	3	HB|K1ABC|FN42|CQ|1
        A	2URtg4DOPiD7	3	HB|K1ABC|FN42|CQ|7
        A	2URtg4DOOiD0	3	HB|K1ABC|FN42|HB|0
        A	1hC3gwiLOTTG	3	HB|DL1ABC|JO62|HB|0
        A	2URtg4DOP+++	3	HB|K1ABC||CQ|7
        A	2OMS2Oz5O7He	3	HB|JA1ABC|PM95|HB|0
        A	3vM8S1qrP650	3	HB|VK3ABC|QF22|CQ|0
        A	Vk64SVAY57aJ	3	DIRECTED|K1ABC|W1XYZ| SNR|-12
        A	Vk64SVAY57aa	3	DIRECTED|K1ABC|W1XYZ| SNR|+05
        A	Vk64SVAY56C0	3	DIRECTED|K1ABC|W1XYZ| HEARING?
        A	Vk64SVAY56G0	3	DIRECTED|K1ABC|W1XYZ| GRID?
        A	Vk64SVAY57m0	3	DIRECTED|K1ABC|W1XYZ| 73
        A	Vk64SVAY56u0	3	DIRECTED|K1ABC|W1XYZ| ACK
        A	Vk64SVAY57M0	3	DIRECTED|K1ABC/P|W1XYZ| RR
        A	Vk64SVGGQBqN	3	DIRECTED|K1ABC|@HB| HEARTBEAT SNR|-08
        A	Vk64SVAY57O0	3	DIRECTED|K1ABC|W1XYZ| QSL?
        A	Vk64SVAY56O0	3	DIRECTED|K1ABC|W1XYZ| STATUS?
        A	Vk64SVAY57y0	1	DIRECTED|K1ABC|W1XYZ|
        A	tYuNz7UT3bdV	0	TEXT|HELLO THERE HOW ARE
        A	+yRyvtZWmy0V	2	TEXT|YOU TODAY MY FRIEND
        A	Vk64SVAY56a0	1	DIRECTED|K1ABC|W1XYZ| MSG
        A	j76yrhasZlxl	0	TEXT|THE NET MEETS TON
        A	k2ZrFMS57haV	0	TEXT|IGHT AT EIGHT K
        A	xL17++++++++	2	TEXT|ZG
        A	zqCJOTeEuCJ+	1	TEXT|GOOD MORNING EVERYONE FROM T
        A	t05wrmF+++++	2	TEXT|HE COAST
        B	UBXVqTvqEMT+	4	TEXT|HELLO THERE HOW ARE
        B	+nlpdUE33m1+	6	TEXT|YOU TODAY MY FRIEND
        E	-YxPnE0FSsx4	6	TEXT|THANKS FOR THE REPORT 73
        A	BvM064oJmiD0	1	COMPOUND1|VK2/K1ABC|| FN42
        A	JzTrVu1XO+be	2	COMPOUND2|W1XYZ|| SNR|-12
        A	J7pGiXNpS+Je	2	COMPOUND2|PA0/W1XYZ|| HEARING?
        A	8QV7LUjGOQ8u	1	COMPOUND1|3DA0XY|| KG53
        A	JzTrVu1XO+cm	2	COMPOUND2|W1XYZ|| SNR|-03
        A	Vk64SVAY56y0	1	DIRECTED|K1ABC|W1XYZ| GRID
        A	uskC++++++++	2	TEXT|FN42
        A	Vk64SVAY56K0	1	DIRECTED|K1ABC|W1XYZ|>
        A	xpiBzBx2uQ0F	0	TEXT|RELAY THIS PLEASE 8W
        """

    func testFramesSayWhatJS8CoreReads() {
        func command(_ c: Int?) -> String { c == 31 ? "  " : c.flatMap { JS8Tables.commands[$0] } ?? "" }
        func report(_ c: Int?, _ n: Int?) -> String {
            guard let n else { return "" }
            return "|" + (JS8Tables.reports.contains(c ?? -1) ? (n < 0 ? "-" : "+") + String(format: "%02d", abs(n)) : String(n))
        }
        for line in read.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            let reading: String
            switch JS8Text.read(f[1], flags: Int(f[2])!) {
            case let .beacon(call, square, cq)?: reading = "HB|\(call)|\(square ?? "")|\(cq == nil ? "HB" : "CQ")|\(cq.flatMap { JS8Tables.calls.firstIndex(of: $0) } ?? 0)"
            case let .directed(from, to, c, n)?: reading = "DIRECTED|\(from)|\(to)|\(command(c))" + report(c, n)
            case let .compound(call, square)?: reading = "COMPOUND1|\(call)||" + (square.map { " " + $0 } ?? "")
            case let .compoundDirected(to, c, n)?: reading = "COMPOUND2|\(to)||\(command(c))" + report(c, n)
            case let .text(t)?: reading = "TEXT|" + t
            case nil: reading = "nothing"
            }
            // Spaces at the ends of lines don't survive in this file.
            XCTAssertEqual(reading.trimmingCharacters(in: .whitespaces), f[3].trimmingCharacters(in: .whitespaces), f[1])
        }
    }

    func testFramesAreFoundInTheirSound() {
        for speed in JS8.Speed.allCases {
            let frames = [("2URtg4DOPiD0", 3), ("Vk64SVAY57aJ", 3)]
            // Two stations at once, with noise a little stronger than both, in 2,500 Hz.
            var x = zip(JS8.sound([frames[0]], hz: 1_000, speed: speed), JS8.sound([frames[1]], hz: 1_512.5, speed: speed)).map { 0.08 * $0 + 0.05 * $1 }
            var random = SystemRandomNumberGenerator()
            let sigma = Float((Double(JS8.rate) / 2 / 2_500).squareRoot()) * 0.12
            for i in x.indices { x[i] += sigma * Float(sqrt(-2 * log(Double.random(in: 1e-12...1, using: &random))) * cos(2 * .pi * Double.random(in: 0...1, using: &random))) }
            let found = JS8.decode(x, speed: speed).sorted { $0.hz < $1.hz }
            XCTAssertEqual(found.map(\.text), frames.map(\.0), "\(speed)")
            XCTAssertEqual(found.map(\.flags), [3, 3])
            if found.count == 2 {
                XCTAssertEqual(found[0].hz, 1_000, accuracy: speed.spacing / 2)
                XCTAssertEqual(found[1].hz, 1_512.5, accuracy: speed.spacing / 2)
                XCTAssertGreaterThan(found[0].snr, found[1].snr)
            }
        }
        XCTAssertTrue(JS8.decode([Float](repeating: 0, count: 144_000), speed: .normal).isEmpty)
    }

    private func frames(_ list: [(String, Int, Double)]) -> [JS8.Frame] { list.map { JS8.Frame(text: $0.0, flags: $0.1, hz: $0.2, snr: -10) } }

    func testFramesBecomeMessages() {
        var m = JS8Messages()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000), dial = 7_078_000.0
        func turn(_ n: Double) -> Date { t0.addingTimeInterval(15 * n) }
        var heard = m.add(frames([("3DvrN-UiOVTm", 3, 900), ("VmQNl+1Q2by0", 1, 1_300)]), speed: .normal, turn: turn(0), dial: dial)
        XCTAssertEqual(heard.map(\.line), ["Q1DEM: @HB HEARTBEAT JJ00"])
        XCTAssertEqual(heard.first?.meaning, "Q1DEM is on the air and listening, from locator JJ00")
        XCTAssertEqual(heard.first?.hz, 7_078_900)
        XCTAssertTrue(heard.first.map { $0.exchange! == ("Q1DEM", nil, "JJ00") } ?? false)
        XCTAssertTrue(m.add(frames([("tYuNk34u0l++", 0, 1_303.125)]), speed: .normal, turn: turn(1), dial: dial).isEmpty, "the text goes on")
        heard = m.add(frames([("+xKttjGtjM++", 0, 1_300)]), speed: .normal, turn: turn(2), dial: dial)
        XCTAssertTrue(heard.isEmpty)
        heard = m.add(frames([("zuZ+++++++++", 2, 1_300)]), speed: .normal, turn: turn(3), dial: dial)
        XCTAssertEqual(heard.map(\.line), ["Q2TOY: Q1DEM HELLO FROM THE DEMO NOBODY IS REALLY HERE"])
        XCTAssertEqual(heard.first?.time, turn(3), "the time of its last frame")
        XCTAssertEqual(heard.first.flatMap { [$0.from, $0.to] }, ["Q2TOY", "Q1DEM"])
        XCTAssertEqual(heard.first?.meaning, "Q2TOY writes to Q1DEM")

        // Begun after its first frame, and the receiver moved on before the last.
        XCTAssertTrue(m.add(frames([("tYuNk34u0l++", 0, 1_300)]), speed: .normal, turn: turn(10), dial: dial).isEmpty)
        XCTAssertEqual(m.flush().map(\.line), ["… HELLO FROM THE …"])
        // A sender that missed a turn has stopped.
        _ = m.add(frames([("VmQNl+1Q2by0", 1, 1_300)]), speed: .normal, turn: turn(20), dial: dial)
        XCTAssertEqual(m.add([], speed: .normal, turn: turn(22), dial: dial).map(\.line), ["Q2TOY: Q1DEM"])
        XCTAssertTrue(m.add(frames([("not a frame!", 3, 500)]), speed: .normal, turn: turn(30), dial: dial).isEmpty)
    }

    func testMessagesSayWhatTheyMean() {
        func heard(_ list: [(String, Int)], speed: JS8.Speed = .normal) -> Message? {
            var m = JS8Messages()
            var out: [Message] = []
            for (n, f) in list.enumerated() { out += m.add([JS8.Frame(text: f.0, flags: f.1, hz: 1_000, snr: -10)], speed: speed, turn: Date(timeIntervalSince1970: speed.period * Double(n)), dial: 14_078_000) }
            return out.first
        }
        let report = heard([("Vk64SVAY57aJ", 3)])
        XCTAssertEqual(report?.line, "K1ABC: W1XYZ SNR -12")
        XCTAssertEqual(report?.meaning, "K1ABC hears W1XYZ at -12 dB, from the United States")
        XCTAssertEqual(heard([("Vk64SVAY56C0", 3)])?.meaning, "K1ABC asks W1XYZ which stations it hears, from the United States")
        XCTAssertEqual(heard([("Vk64SVAY57M0", 3)])?.line, "K1ABC/P: W1XYZ RR")
        XCTAssertEqual(heard([("2URtg4DOPiD1", 3)])?.line, "K1ABC: CQ DX FN42")
        XCTAssertEqual(heard([("2URtg4DOPiD1", 3)])?.meaning, "K1ABC calls distant stations, from locator FN42 in the United States")
        let note = heard([("Vk64SVAY56a0", 1), ("j76yrhasZlxl", 0), ("k2ZrFMS57haV", 0), ("xL17++++++++", 2)])
        XCTAssertEqual(note?.line, "K1ABC: W1XYZ MSG THE NET MEETS TONIGHT AT EIGHT", "its checksum agreed and is left out")
        XCTAssertEqual(note?.meaning, "K1ABC leaves a message for W1XYZ, from the United States")
        // JS8Call leaves out the sender's own call at the beginning of plain text.
        let text = heard([("zqCJOTeEuCJ+", 1), ("t05wrmF+++++", 2)])
        XCTAssertEqual(text?.line, "GOOD MORNING EVERYONE FROM THE COAST")
        XCTAssertEqual(text?.meaning, "Text whose sender wasn’t heard")
        XCTAssertEqual(heard([("Vk64SVAY57y0", 1), ("UBXVqTvqEMT+", 4), ("+nlpdUE33m1+", 6)], speed: .fast)?.line, "K1ABC: W1XYZ HELLO THERE HOW ARE YOU TODAY MY FRIEND")
        let long = heard([("BvM064oJmiD0", 1), ("JzTrVu1XO+be", 2)])
        XCTAssertEqual(long?.line, "VK2/K1ABC: W1XYZ SNR -12")
        XCTAssertEqual(heard([("Vk64SVAY56y0", 1), ("uskC++++++++", 2)]).map { $0.exchange?.square }, "FN42")
        XCTAssertEqual(heard([("Vk64SVGGQBqN", 3)])?.meaning, "K1ABC answers the heartbeat of the group @HB, which arrives at -08 dB, from the United States")
    }
}
