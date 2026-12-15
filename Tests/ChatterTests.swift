import XCTest
import Accelerate

/// What tells conversations from noise.
final class ChatterTests: XCTestCase {
    private func gauss() -> Float { (-2 * log(Float.random(in: 1e-6...1))).squareRoot() * cos(2 * .pi * Float.random(in: 0..<1)) }
    /// A strength that changes from moment to moment, as a logarithm.
    private func life(_ n: Int = 700) -> [Float] { (0..<n).map { _ in 0.5 * gauss() } }
    private func channel(_ mhz: Double, _ snr: Float, _ shared: [Float], own: Float = 0.2, jump: Int? = nil, copies: [Double] = []) -> Twins.Channel {
        .init(hz: mhz * 1e6, snr: snr, levels: shared.enumerated().map { i, v in exp(v + own * gauss() + (jump.map { i >= $0 } == true ? 4 : 0) + sin(Float(i) / 200)) }, copies: copies)
    }

    /// Two seconds of CB radio around 27.2 MHz: a voice-like buzz in syllables, sent in AM or FM, in noise.
    /// `talks`: whether somebody speaks, or the radio is only keyed. `carrier`: whether anything is sent at all.
    private func cb(_ mode: Mode, offset: Double, snr dB: Double, seconds: Double = 2, talks: Bool = true, carrier: Bool = true) -> (x: IQ, noise: Float) {
        let n = Int(seconds * Rate.radio), sigma = Float((Rate.radio / (2 * 13_000 * pow(10, dB / 10))).squareRoot())
        var re = [Float](repeating: 0, count: n), im = re, pitch = 0.0, phase = 0.0
        for i in 0..<n {
            let t = Double(i) / Rate.radio
            pitch += (130 + 30 * sin(2 * .pi * 0.8 * t)) / Rate.radio
            let v = (talks ? 1 : 0) * max(0, sin(2 * .pi * 2.1 * t)) * (sin(2 * .pi * pitch) + 0.6 * sin(4 * .pi * pitch) + 0.4 * sin(6 * .pi * pitch) + 0.3 * sin(10 * .pi * pitch)) / 2.3
            let strength = mode == .am ? 1 + 0.8 * v : 1
            phase += 2 * .pi * (offset + (mode == .nfm ? 2_500 * v : 0)) / Rate.radio
            let on: Float = carrier ? 1 : 0
            re[i] = on * Float(strength * cos(phase)) + sigma * gauss(); im[i] = on * Float(strength * sin(phase)) + sigma * gauss()
        }
        return (IQ(re: re, im: im), 2 * sigma * sigma / Float(Rate.radio))
    }
    /// CB radio is FM in most of Europe and AM in some countries. What was followed shows which, whichever way it was taken
    /// for at first, also when it is weak. The sound that is kept and judged is the one that makes sense.
    func testCBShowsWhetherItIsAMOrFM() {
        let centre = 27.2e6, hz = 27.185e6
        for (sent, dB, taken) in [(Mode.am, 30.0, Mode.nfm), (.nfm, 30.0, .am), (.am, 12.0, .am), (.nfm, 12.0, .nfm), (.am, 12.0, .nfm), (.nfm, 12.0, .am)] {
            let s = Signal(id: "cb", hz: hz, mode: taken, name: "", band: "CB radio", category: .cb, snr: Float(dB), firstSeen: Date(), lastSeen: Date())
            let tap = LoopTap(s, centre: centre), (x, noise) = cb(sent, offset: hz - centre, snr: dB)
            var heard: [Float] = []
            tap.hears = { heard += $0 }
            for i in stride(from: 0, to: x.count - Rate.block + 1, by: Rate.block) { _ = tap.process(IQ(re: Array(x.re[i..<i + Rate.block]), im: Array(x.im[i..<i + Rate.block])), noise: noise) }
            let kept = tap.take(), what = "\(sent) at \(Int(dB)) dB, taken for \(taken)"
            XCTAssertEqual(tap.heardAs, sent, what)
            XCTAssertEqual(heard.count, kept.count, what)
            let loud = vDSP.rootMeanSquare(heard)
            if dB > 20 { XCTAssertGreaterThan(loud, 0.06, "the voice, not what the wrong demodulator makes of it: " + what) }
        }
        // Somebody who tunes in chose the mode, so it stays.
        let live = LoopTap(Signal(id: "cb", hz: hz, mode: .nfm, name: "", band: "CB radio", category: .cb, snr: 30, firstSeen: Date(), lastSeen: Date()), centre: centre, measures: false)
        let (x, noise) = cb(.am, offset: hz - centre, snr: 30)
        for i in stride(from: 0, to: x.count - Rate.block + 1, by: Rate.block) { _ = live.process(IQ(re: Array(x.re[i..<i + Rate.block]), im: Array(x.im[i..<i + Rate.block])), noise: noise) }
        XCTAssertNil(live.heardAs)
    }

    /// What it was heard as, after `seconds` of it.
    private func heardAs(_ sent: Mode, _ dB: Double, taken: Mode, seconds: Double = 4, talks: Bool = true, carrier: Bool = true) -> Mode? {
        let centre = 27.2e6, hz = 27.185e6
        let s = Signal(id: "cb", hz: hz, mode: taken, name: "", band: "CB radio", category: .cb, snr: Float(dB), firstSeen: Date(), lastSeen: Date())
        let tap = LoopTap(s, centre: centre), (x, noise) = cb(sent, offset: hz - centre, snr: dB, seconds: seconds, talks: talks, carrier: carrier)
        for i in stride(from: 0, to: x.count - Rate.block + 1, by: Rate.block) { _ = tap.process(IQ(re: Array(x.re[i..<i + Rate.block]), im: Array(x.im[i..<i + Rate.block])), noise: noise) }
        return tap.heardAs
    }
    /// Most CB radio around here arrives only a little above the noise. A few seconds of a voice tell there too. A radio keyed
    /// without a voice, and noise alone, never pass for FM: in weak signals the phase slips by whole turns now and then.
    func testWeakCBShowsWhetherItIsAMOrFM() {
        for dB in [8.0, 6.0] {
            for (sent, taken) in [(Mode.am, Mode.nfm), (.am, .am), (.nfm, .am), (.nfm, .nfm)] {
                XCTAssertEqual(heardAs(sent, dB, taken: taken), sent, "\(sent) at \(Int(dB)) dB, taken for \(taken)")
            }
            for taken in [Mode.am, .nfm] {
                XCTAssertNil(heardAs(.am, dB, taken: taken, talks: false), "a carrier without a voice at \(Int(dB)) dB, taken for \(taken)")
            }
        }
        for taken in [Mode.am, .nfm] { XCTAssertNil(heardAs(.am, 6, taken: taken, seconds: 10, carrier: false), "noise alone, taken for \(taken)") }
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
