import AVFoundation
import SoundAnalysis

/// Tells whether somebody is talking, with the sound classifier built into macOS.
final class SpeechDetector: NSObject, SNResultsObserving {
    private let queue = DispatchQueue(label: "speech", qos: .utility)
    private let lock = NSLock()
    private var analyzer: SNAudioStreamAnalyzer?
    private var position: AVAudioFramePosition = 0
    private var waiting: [Float] = []
    private var best: Float = 0, spoken = 0, judged = 0, lastSpoken = 0
    private static let format = AVAudioFormat(standardFormatWithSampleRate: LoopStore.rate, channels: 1)!
    static let enough: Float = 0.5

    /// Highest certainty so far, how many stretches held speech, and how many were judged.
    var result: (best: Float, spoken: Int, judged: Int) { lock.withLock { (best, spoken, judged) } }
    /// Seconds of sound since the last word.
    var wordless: Double { lock.withLock { Double(judged - lastSpoken) * 0.75 } }

    /// `x` at the loops' sample rate. Judged in stretches of 1.5 s, off the caller's thread.
    func add(_ x: [Float], now: Bool = false) {
        waiting += x
        guard waiting.count >= 6_000 || now else { return }
        let part = waiting
        waiting = []
        queue.async { [self] in
            if analyzer == nil {
                let a = SNAudioStreamAnalyzer(format: Self.format)
                guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return }
                request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 24_000)
                request.overlapFactor = 0.5
                try? a.add(request, withObserver: self)
                analyzer = a
            }
            let b = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(part.count))!
            b.frameLength = AVAudioFrameCount(part.count)
            part.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: part.count) }
            analyzer?.analyze(b, atAudioFramePosition: position)
            position += AVAudioFramePosition(part.count)
        }
    }
    /// A short call may not fill a stretch; silence after it lets it be judged all the same.
    func settle() { add([Float](repeating: 0, count: 30_000), now: true) }
    func wait() { queue.sync {} }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        let c = Float((result as? SNClassificationResult)?.classification(forIdentifier: "speech")?.confidence ?? 0)
        lock.withLock { judged += 1; best = max(best, c); if c > Self.enough { spoken += 1; lastSpoken = judged } }
    }
}

/// What experience says about one frequency.
struct Channel: Codable, Identifiable, Equatable {
    var id: Int { Int((hz / 100).rounded()) }
    var hz: Double
    var mode: Mode
    var looks = 0.0, hits = 0.0
    var since: Date
    var lastVoice: Date?
    var restsUntil = Date.distantPast
    var rest = 0.0
    /// How often in a row it went on for minutes without a pause.
    var endless = 0
    /// Of a repeater: what it calls itself, and the low tone it sends all the time.
    var call: String?, tone: Double?

    /// A broadcast or a recorded announcement such as airport weather, not a conversation:
    /// it never paused twice in a row, or was there at practically every look for half an hour.
    func isConstant(now: Date = Date()) -> Bool { endless >= 2 || looks >= 30 && hits / looks > 0.95 && now.timeIntervalSince(since) > 1_800 }

    mutating func look(_ there: Bool) {
        looks += 1
        if there { hits += 1 } else { rest = 0 }
        if looks > 400 { looks /= 2; hits /= 2 }
    }
    /// Nothing worth hearing for now; look away a little longer each time.
    mutating func ignore(now: Date, first: Double = 60, longest: Double = 7_200) {
        rest = min(longest, max(first, rest * 3))
        restsUntil = now.addingTimeInterval(rest)
    }
}

/// Which frequencies carry conversations, and which the user doesn't want.
struct ChatterPlan: Codable, Equatable {
    enum Place: String, Codable, CaseIterable, Identifiable {
        case airband = "Airband", ham = "Ham radio", marine = "Marine", cb = "CB radio", services = "VHF services", shortwave = "Short-wave aircraft", military = "Military airband"
        var id: String { rawValue }
    }
    struct Blocked: Codable, Equatable, Identifiable { var hz: Double, name: String, since: Date; var id: Double { hz } }

    var isOn = true
    var places = Set(Place.allCases)
    /// Stays with a conversation until it's over, however long it takes.
    var staysUntilOver = true
    var blocked: [Blocked] = []
    /// Constant transmissions the user wants anyway.
    var wanted: [Double] = []

    static let width = 4_000.0
    func blocks(_ hz: Double) -> Bool { blocked.contains { abs($0.hz - hz) < Self.width } }
    func wants(_ hz: Double) -> Bool { wanted.contains { abs($0 - hz) < Self.width } }

    static func place(_ band: Band) -> Place? {
        switch band.name {
        case "Airband": .airband
        case "Military airband": .military
        case "HF aircraft": .shortwave
        case "Marine VHF": .marine
        case "CB radio": .cb
        case "VHF services": .services
        default: band.category == .ham && band.mode != .cw || band.name == "2 m satellites" ? .ham : nil
        }
    }
    func covers(_ d: Detection) -> Bool {
        guard d.mode == .am || d.mode == .nfm || d.mode == .usb || d.mode == .lsb, let band = BandPlan.band(at: d.hz), let p = Self.place(band), places.contains(p) else { return false }
        if let mark = BandPlan.landmark(near: d.hz), mark.isData, !mark.name.contains("SSTV") { return false }
        return !blocks(d.hz)
    }
    /// Where the repeaters are. Both sides of a conversation can be heard there, from far away and with little effort.
    func repeaters(among all: [Double]) -> [Double] {
        guard places.contains(.ham) else { return [] }
        let bands = BandPlan.bands.filter(\.isRepeaters)
        return all.filter { w in bands.contains { $0.range.upperBound > w - Detector.usable && $0.range.lowerBound < w + Detector.usable } }
    }
    /// Receiver windows that hold any of it.
    func windows(among all: [Double] = Scanner.windows) -> [Double] {
        let bands = BandPlan.bands.filter { b in Self.place(b).map(places.contains) == true }
        return all.filter { w in bands.contains { $0.range.upperBound > w - Detector.usable && $0.range.lowerBound < w + Detector.usable } }
    }
}

extension ChatterPlan {
    /// Plans saved by earlier versions know less.
    init(from decoder: any Swift.Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        isOn = try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? isOn
        places = try c.decodeIfPresent(Set<Place>.self, forKey: .places) ?? places
        staysUntilOver = try c.decodeIfPresent(Bool.self, forKey: .staysUntilOver) ?? staysUntilOver
        blocked = try c.decodeIfPresent([Blocked].self, forKey: .blocked) ?? blocked
        wanted = try c.decodeIfPresent([Double].self, forKey: .wanted) ?? wanted
    }
}

/// When a conversation counts as over.
struct Patience: Equatable {
    /// Seconds of silence after which nobody is expected to answer any more: at first, and once there was an answer.
    var first = 6.0, later = 6.0
    /// Goes on for as long as somebody speaks. Otherwise two minutes without a pause are enough.
    var isOpenEnded = false
    /// Hams talk for minutes. Elsewhere, whoever never pauses is a recording, such as airport weather.
    var isHam = false

    static func on(_ hz: Double, _ plan: ChatterPlan) -> Patience {
        let band = BandPlan.band(at: hz), isHam = band?.category == .ham || band?.name == "2 m satellites"
        guard plan.staysUntilOver else { return Patience(isHam: isHam) }
        // Without a repeater, often only one of the two can be heard, and the other one may talk for a while.
        return isHam ? Patience(first: 30, later: band!.isRepeaters ? 30 : 60, isOpenEnded: true, isHam: true) : Patience(first: 8, later: 12, isOpenEnded: true)
    }
}

/// How a conversation went so far: who spoke for how long, and the pauses.
struct Course {
    private(set) var openFor = 0.0, closedFor = 0.0, stretch = 0.0, parts = 0
    /// All pauses so far.
    private var paused = 0.0

    /// One block of sound, 10 ms. Returns the length of the pause that has just ended.
    mutating func add(open: Bool) -> Double? {
        guard open else { closedFor += 0.01; return nil }
        var pause: Double?
        if closedFor > 0 || parts == 0 { parts += 1; paused += closedFor; pause = closedFor; stretch = 0 }
        closedFor = 0; openFor += 0.01; stretch += 0.01
        return pause
    }
    /// What was said so far has been put away, and the conversation goes on.
    mutating func restart() { parts = 1 }

    /// Never pauses, so it's a recorded announcement or a broadcast, and one endless talker mustn't hold the receiver.
    func isEndless(_ p: Patience) -> Bool { p.isOpenEnded ? !p.isHam && openFor > 120 && paused < openFor * 0.08 : stretch > 120 }
    /// For something in which somebody spoke. `wordless` is how long the last word is ago, in seconds of sound.
    func isOver(_ p: Patience, wordless: Double) -> Bool {
        // Some carriers stay on when nobody speaks any more.
        closedFor > (parts > 1 ? p.later : p.first) || isEndless(p) || p.isOpenEnded && wordless > 60
    }
}

/// Follows one frequency from the first sign of life until the conversation is over.
final class Follower {
    let tap: LoopTap
    let detector = SpeechDetector()
    let patience: Patience
    private(set) var began: Date
    private(set) var course = Course()
    /// Pictures sent by hams are as welcome as their voices.
    private(set) var hadPicture = false
    var getsPicture: Bool { tap.decoders.contains { ($0 as? SSTV)?.isReceiving == true } }

    init(_ tap: LoopTap, at time: Date, _ patience: Patience = Patience()) { self.tap = tap; began = time; self.patience = patience; tap.hears = { [detector] in detector.add($0) } }

    func process(_ x: IQ, noise: Float, at time: Date) {
        _ = tap.process(x, noise: noise, at: time)
        if getsPicture { hadPicture = true }
        if let pause = course.add(open: tap.open) { if pause > 1 { tap.pause(0.35) } }
        else if course.parts > 0, abs(course.closedFor - 0.2) < 0.005 { detector.settle() }
    }
    var speaks: Bool { detector.result.spoken > 0 }
    var isEndless: Bool { course.isEndless(patience) }
    func restart(at time: Date) { began = time; course.restart() }

    enum Verdict { case stay, finished, pointless }
    var verdict: Verdict {
        if getsPicture { return .stay }
        if speaks { return course.isOver(patience, wordless: detector.wordless) ? .finished : .stay }
        return course.closedFor > 2.5 || course.openFor > 5 && detector.result.judged >= 2 || course.openFor > 9 ? .pointless : .stay
    }
}
