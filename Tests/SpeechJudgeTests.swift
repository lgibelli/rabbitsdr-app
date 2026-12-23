import XCTest

/// Whether somebody speaks: the app's own measurement, for Linux and Windows, and on a Mac also what macOS says to the same sound.
final class SpeechJudgeTests: XCTestCase {
    private struct Sound { var name: String, x: [Float], isVoice: Bool }

    /// Everything the demo sends, but for FM radio and the satellite, as it comes out of the receiver, and noise in every mode.
    private static var made: [Sound]?
    private func sounds() -> [Sound] {
        if let made = Self.made { return made }
        let ready = Date(timeIntervalSinceNow: 30), spoken = DemoSource.stations.map(\.speech).filter { !$0.isEmpty }
        while spoken.contains(where: { DemoVoice.shared.sound($0).isEmpty }), Date() < ready { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) }
        func heard(_ hz: Double, _ mode: Mode, _ source: RadioSource, _ centre: Double) -> [Float] {
            source.tune(centre)
            let tap = LoopTap(Signal(id: "x", hz: hz, mode: mode, name: "", band: "", category: .other, snr: 20, firstSeen: Date(), lastSeen: Date()), centre: centre, measures: false)
            var out: [Float] = []
            tap.hears = { out += $0 }
            for _ in 0..<1_200 { _ = tap.process(source.read()!, noise: 1e-20) }
            return out
        }
        var all: [Sound] = []
        for s in DemoSource.stations where s.mode != .wfm && s.mode != .lrpt && (s.speech.isEmpty || !DemoVoice.shared.sound(s.speech).isEmpty) {
            let demo = DemoSource(realtime: false, epoch: Date(timeIntervalSince1970: 1_800_002_520))
            all.append(.init(name: "\(Int(s.hz / 1e3)) kHz", x: heard(s.hz, s.mode, demo, s.hz + (s.hz < 400_000 ? 100_000 : -100_000)), isVoice: !s.speech.isEmpty))
        }
        // Nothing is sent there.
        for (hz, mode) in [(150.3e6, Mode.nfm), (128.3e6, .am), (12.3e6, .usb), (5.3e6, .lsb)] { all.append(.init(name: "noise in \(mode.title)", x: heard(hz, mode, DemoSource(realtime: false), hz - 100_000), isVoice: false)) }
        Self.made = all
        return all
    }
    private func judge(_ x: [Float], _ judge: SpeechJudge) -> (talks: Bool, stretches: [Bool]) {
        var stretches: [Bool] = []
        final class Listener: SpeechJudge {
            let judge: SpeechJudge, note: (Bool) -> Void
            init(_ j: SpeechJudge, _ n: @escaping (Bool) -> Void) { judge = j; note = n }
            func hear(_ x: [Float], tell: @escaping (Int64, Float) -> Void) { judge.hear(x) { self.note($1 > SpeechDetector.enough); tell($0, $1) } }
        }
        let d = SpeechDetector(Listener(judge) { stretches.append($0) })
        for i in stride(from: 0, to: x.count, by: 2_400) { d.add(Array(x[i..<min(x.count, i + 2_400)])) }
        d.settle(); d.wait()
        return (d.talks, stretches)
    }

    /// Elsewhere the robot speaks in the demo. On a Mac the Mac does, and some of its lines are at the limit of what our measurement
    /// hears: the one in AM is missed in about every second run, depending on the noise. A Mac doesn't use this measurement, so
    /// there the voices count only by their stretches, and everything else in full.
    #if canImport(AVFoundation) && !PORTABLE
    private let robotSpeaks = false
    #else
    private let robotSpeaks = true
    #endif
    func testVoicesAreToldFromEverythingElse() {
        for s in sounds() where robotSpeaks || !s.isVoice { XCTAssertEqual(judge(s.x, OwnJudge()).talks, s.isVoice, s.name) }
    }
    /// The robot's voice is the same on every system, also in noise.
    func testTheRobotCountsAsSomebody() {
        var dice = TypingCase.Dice()
        let voice = RobotVoice.speak("This is only a demonstration. There is no sea behind this message, and nobody answers.")
        for noise in [Float(0), 0.02, 0.08] {
            let x = voice.map { $0 + noise * dice.normal() }, own = judge(x, OwnJudge())
            XCTAssertTrue(own.talks, "\(noise)"); XCTAssertGreaterThan(own.stretches.count { $0 } * 10, own.stretches.count * 6, "\(noise)")
        }
        XCTAssertFalse(judge((0..<240_000).map { _ in 0.2 * dice.normal() }, OwnJudge()).talks)
        XCTAssertFalse(judge([Float](repeating: 0, count: 240_000), OwnJudge()).talks)
    }
    /// Stretches begin every 0.75 s, whatever the pieces are in which the sound comes.
    func testStretchesFollowEachOther() {
        for piece in [2_400, 6_001, 100_000] {
            let j = OwnJudge(), x = [Float](repeating: 0.1, count: 240_000)
            var begins: [Int64] = []
            for i in stride(from: 0, to: x.count, by: piece) { j.hear(Array(x[i..<min(x.count, i + piece)])) { b, _ in begins.append(b) } }
            XCTAssertEqual(begins, (0..<begins.count).map { Int64($0) * 18_000 }); XCTAssertEqual(begins.count, 12)
        }
    }
    #if canImport(SoundAnalysis)
    func testAgreesWithTheMac() {
        var same = 0, all = 0, talk = 0, sure = 0
        let some = sounds()
        for s in some {
            let own = judge(s.x, OwnJudge()), mac = judge(s.x, AppleJudge()), n = min(own.stretches.count, mac.stretches.count)
            let alike = zip(own.stretches, mac.stretches).count { $0 == $1 }
            same += alike; all += n; talk += own.talks == mac.talks ? 1 : 0
            if own.talks == mac.talks || s.isVoice && !robotSpeaks { sure += 1 }
            if alike < n || own.talks != mac.talks { print("\(s.name): \(alike) of \(n) stretches alike, own \(own.talks), macOS \(mac.talks)") }
        }
        print("Speech: the same answer in \(same) of \(all) stretches, and for \(talk) of \(some.count) sounds")
        XCTAssertGreaterThan(Double(same), 0.95 * Double(all)); XCTAssertGreaterThanOrEqual(sure, some.count - 1)
    }
    #endif
}
