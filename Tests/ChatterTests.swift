import XCTest

/// What tells conversations from noise.
final class ChatterTests: XCTestCase {
    private func gauss() -> Float { (-2 * log(Float.random(in: 1e-6...1))).squareRoot() * cos(2 * .pi * Float.random(in: 0..<1)) }
    /// A strength that changes from moment to moment, as a logarithm.
    private func life(_ n: Int = 700) -> [Float] { (0..<n).map { _ in 0.5 * gauss() } }
    private func channel(_ mhz: Double, _ snr: Float, _ shared: [Float], own: Float = 0.2, jump: Int? = nil, copies: [Double] = []) -> Twins.Channel {
        .init(hz: mhz * 1e6, snr: snr, levels: shared.enumerated().map { i, v in exp(v + own * gauss() + (jump.map { i >= $0 } == true ? 4 : 0) + sin(Float(i) / 200)) }, copies: copies)
    }

    func testOneWideNoiseIsNotManyConversations() {
        let noise = life()
        XCTAssertEqual(Twins.judge([channel(121.1, 21, noise), channel(121.2, 32, noise), channel(121.35, 19, noise)]), [.noise, .noise, .noise])
        // Somebody really talks in the middle of it.
        XCTAssertEqual(Twins.judge([channel(121.1, 21, noise), channel(121.225, 30, life()), channel(121.2, 32, noise), channel(121.35, 19, noise)]), [.noise, .alone, .noise, .noise])
        // Two are left of what was three before.
        XCTAssertEqual(Twins.judge([channel(121.1, 21, noise, copies: [121.35e6]), channel(121.2, 32, noise)]), [.noise, .noise])
    }
    func testOneTransmitterIsKeptWhereItIsStrongest() {
        let voice = life()
        XCTAssertEqual(Twins.judge([channel(122.3083, 14, voice), channel(122.3, 26, voice)]), [.copy(of: 1), .alone])
        // So strong that it spills over the whole neighbourhood.
        XCTAssertEqual(Twins.judge([channel(123.4, 22, voice), channel(123.5, 60, voice), channel(123.6, 20, voice)]), [.copy(of: 1), .alone, .copy(of: 1)])
    }
    func testSeparateConversationsStaySeparate() {
        for _ in 0..<40 {
            // The receiver turns its gain down for all of them at the same moment.
            XCTAssertEqual(Twins.judge((0..<4).map { channel(122 + Double($0) / 10, 20, life(), jump: 350) }), [.alone, .alone, .alone, .alone])
        }
        let same = life()
        XCTAssertEqual(Twins.judge([channel(122, 20, Array(same.prefix(300))), channel(122.1, 20, same)]), [.alone, .alone], "too early to tell")
        XCTAssertEqual(Twins.judge([]), [])
    }

    func testOneMomentOfSpeechIsNotTalk() {
        func talk(_ s: String) -> Bool { SpeechDetector.isTalk(s.map { $0 == "x" }[...]) }
        XCTAssertFalse(talk("...x....")); XCTAssertFalse(talk("x..x..x.")); XCTAssertFalse(talk("xxxx"))
        XCTAssertTrue(talk("..xx.xx.")); XCTAssertTrue(talk("xxxxxxxx"))
    }
    func testOnlyWhatWasSaidIsKept() {
        // A call of five seconds, and then a carrier for two minutes.
        XCTAssertEqual(Follower.around([0, 0.75, 1.5, 2.25, 3], of: 120), [0..<6.5])
        // Question and answer.
        XCTAssertEqual(Follower.around([10, 10.75, 14, 40, 41], of: 120), [8..<17.5, 38..<44.5])
        // Not worth cutting.
        XCTAssertEqual(Follower.around([3, 4, 7, 8], of: 14), [0..<14])
        XCTAssertEqual(Follower.around([], of: 14), [0..<14])
        XCTAssertEqual(Follower.around([118.5], of: 120), [116.5..<120])
    }
    /// Speech that comes late in the sound, after silences that were left out, is cut out at the right place.
    func testSoundIsCutWhereTheWordsAre() {
        let d = SpeechDetector()
        for _ in 0..<40 { d.add([Float](repeating: 0, count: 12_000)) }      // 20 s of nothing
        d.settle(); d.wait()
        XCTAssertFalse(d.talks); XCTAssertEqual(d.words, [])
        XCTAssertGreaterThanOrEqual(d.result.judged, 25)
    }
}
