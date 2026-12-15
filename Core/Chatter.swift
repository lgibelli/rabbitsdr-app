import Accelerate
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
    /// Stretches of 1.5 s, one begins every 0.75 s: where in the sound, in seconds, and whether somebody spoke.
    private var stretches: [(at: Double, speech: Bool)] = [], talked = false
    /// Silence that was added only for judging, as positions in what the analyser got. Only used on the queue.
    private var pads: [Range<Int64>] = []
    private static let format = AVAudioFormat(standardFormatWithSampleRate: LoopStore.rate, channels: 1)!
    static let enough: Float = 0.5

    /// Highest certainty so far, how many stretches held speech, and how many were judged.
    var result: (best: Float, spoken: Int, judged: Int) { lock.withLock { (best, spoken, judged) } }
    /// Somebody talks for seconds on end. For a moment noise often sounds like speech, and in two minutes of it one such moment is nearly certain.
    static func isTalk(_ latest: ArraySlice<Bool>) -> Bool { latest.count == 8 && latest.count { $0 } >= 4 }
    var talks: Bool { lock.withLock { talked || stretches.count < 8 && spoken > 0 && stretches.count { $0.speech } * 3 >= stretches.count } }
    /// Not certain yet, but worth ten more seconds.
    var mayTalk: Bool { talks || lock.withLock { stretches.count < 14 && spoken > 0 } }
    /// Where the words are, in seconds of sound.
    var words: [Double] { lock.withLock { stretches.filter(\.speech).map(\.at) } }
    /// Seconds of sound since the last word.
    var wordless: Double { lock.withLock { Double(judged - lastSpoken) * 0.75 } }

    /// `x` at the loops' sample rate. Judged in stretches of 1.5 s, off the caller's thread.
    func add(_ x: [Float]) {
        waiting += x
        if waiting.count >= 6_000 { judge(waiting); waiting = [] }
    }
    private func judge(_ part: [Float], isPad: Bool = false) {
        queue.async { [self] in
            if isPad { pads.append(Int64(position)..<Int64(position) + Int64(part.count)) }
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
    func settle() {
        if !waiting.isEmpty { judge(waiting); waiting = [] }
        judge([Float](repeating: 0, count: 30_000), isPad: true)
    }
    func wait() { queue.sync {} }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        let c = Float((result as? SNClassificationResult)?.classification(forIdentifier: "speech")?.confidence ?? 0)
        let begin = Int64(((result as? SNClassificationResult)?.timeRange.start.seconds ?? 0) * LoopStore.rate), middle = begin + Int64(0.75 * LoopStore.rate)
        let added = pads.reduce(Int64(0)) { $0 + max(0, min(begin, $1.upperBound) - $1.lowerBound) }, isPad = pads.contains { $0.contains(middle) }
        lock.withLock {
            judged += 1; best = max(best, c)
            if c > Self.enough { spoken += 1; lastSpoken = judged }
            guard c > Self.enough || !isPad else { return }
            stretches.append((Double(begin - added) / LoopStore.rate, c > Self.enough))
            if !talked { talked = Self.isTalk(stretches.suffix(8).map(\.speech)[...]) }
        }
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
    /// For the last transmissions: how long the carrier stayed on after the voice, in seconds.
    var tails: [Double]?
    /// DMR, D-STAR or Fusion, and what they said about themselves.
    var digital: DigitalVoice.Heard?

    /// How transmissions here end. A repeater waits a moment for the next one to speak, and a radio stops at once.
    enum Ending: Equatable { case lingers(Double), stops }
    var ending: Ending? {
        guard let t = tails, t.count >= 3 else { return nil }
        let long = t.filter { $0 >= 0.9 }.sorted(), short = t.count { $0 < 0.5 }
        if long.count * 4 >= t.count * 3 { return .lingers(long[long.count / 2]) }
        return short * 4 >= t.count * 3 ? .stops : nil
    }
    var isRepeater: Bool { call != nil || digital?.repeater == true || ending.map { if case .lingers = $0 { true } else { false } } == true }
    /// In a few words, for the list of signals.
    var summary: String? {
        if let digital { return digital.summary }
        guard call != nil || tone != nil || ending != nil else { return nil }
        var parts = [isRepeater ? "Repeater" : "Ham radio"]
        switch ending {
        case .lingers(let s)? where call == nil: parts.append("its carrier stays on \(Self.seconds(s)) after each turn")
        case .stops? where call == nil: parts.append("talking directly, without a repeater")
        default: break
        }
        if let tone { parts.append(String(format: "sends a low tone of %.1f Hz", tone)) }
        return parts.joined(separator: ", ")
    }
    /// To the nearest half second.
    static func seconds(_ s: Double) -> String {
        let h = (s * 2).rounded() / 2
        return "about " + (h == h.rounded() ? "\(Int(h))" : String(format: "%.1f", h)) + (h == 1 ? " second" : " seconds")
    }
    /// How many transmissions were received here and how long they took together, when the last one ended, and since when they're counted.
    private(set) var transmissions: Int?, airtime: Double?, lastUse: Date?, counted: Date?

    mutating func count(_ n: Int, _ seconds: Double, at now: Date) {
        guard n > 0 || seconds > 0 else { return }
        transmissions = (transmissions ?? 0) + n; airtime = (airtime ?? 0) + seconds; lastUse = max(lastUse ?? now, now); counted = min(counted ?? now, now)
    }
    /// Versions before this didn't count. What they recorded says how often somebody talked in the last days.
    static func counting(_ recordings: [Recording], in all: [Channel]) -> [Channel] {
        guard all.allSatisfy({ $0.transmissions == nil }) else { return all }
        var out = all
        for r in recordings where r.kind == .chatter && r.seconds > 0 {
            let end = r.start.addingTimeInterval(r.seconds), reach = r.mode == .usb || r.mode == .lsb ? 1_500.0 : 50
            let i = out.indices.filter { out[$0].mode == r.mode && abs(out[$0].hz - r.hz) <= reach }.min { abs(out[$0].hz - r.hz) < abs(out[$1].hz - r.hz) } ?? { out.append(Channel(hz: r.hz, mode: r.mode, since: r.start)); return out.count - 1 }()
            out[i].count(r.parts, r.seconds, at: end)
            out[i].counted = min(out[i].counted!, r.start)
        }
        return out
    }

    /// A broadcast or a recorded announcement such as airport weather, not a conversation:
    /// it never paused twice in a row, or was there at practically every look for half an hour.
    func isConstant(now: Date = Date()) -> Bool { endless >= 2 && !isOftenGone || looks >= 30 && hits / looks > 0.95 && now.timeIntervalSince(since) > 1_800 }
    /// What never pauses is there at nearly every look, even when it comes in weakly.
    private var isOftenGone: Bool { looks >= 20 && hits < looks / 2 }

    mutating func look(_ there: Bool) {
        looks += 1
        if there { hits += 1 } else { rest = 0 }
        if looks > 400 { looks /= 2; hits /= 2 }
        // A long noise, or somebody who talked for minutes, isn't left out for ever.
        if endless >= 2, isOftenGone { endless = 0 }
    }
    /// It went on for minutes without a pause, so it's left alone for a while, and longer each time.
    mutating func goesOn(now: Date) {
        endless += 1
        if endless == 2 { looks = 0; hits = 0 }     // from here on, only what comes now counts
        ignore(now: now, longest: 1_800)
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
    /// Listens only at the bookmarks, like the memory scan of a scanner, and nowhere else.
    var onlyMarks = false
    /// The bookmarked frequencies where people talk. The app keeps them in step with the bookmarks, so they aren't saved here.
    var marks: [Double] = []
    enum CodingKeys: String, CodingKey { case isOn, places, staysUntilOver, blocked, wanted, onlyMarks }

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
    /// The modes people talk in.
    static func talks(_ m: Mode) -> Bool { m == .am || m == .nfm || m == .usb || m == .lsb }
    func covers(_ d: Detection) -> Bool {
        guard Self.talks(d.mode) else { return false }
        if onlyMarks { return marks.contains { abs($0 - d.hz) < Self.width } && !blocks(d.hz) }
        guard let band = BandPlan.band(at: d.hz), let p = Self.place(band), places.contains(p) else { return false }
        if let mark = BandPlan.landmark(near: d.hz), mark.isData, !mark.name.contains("SSTV") { return false }
        return !blocks(d.hz)
    }
    /// Where the repeaters are. Both sides of a conversation can be heard there, from far away and with little effort.
    func repeaters(among all: [Double]) -> [Double] {
        guard places.contains(.ham), !onlyMarks else { return [] }
        let bands = BandPlan.bands.filter(\.isRepeaters)
        return all.filter { w in bands.contains { $0.range.upperBound > w - Detector.usable && $0.range.lowerBound < w + Detector.usable } }
    }
    /// Receiver windows that hold any of it.
    func windows(among all: [Double] = Scanner.windows) -> [Double] {
        if onlyMarks {
            // Each bookmark from the window nearest to it, so that none is looked at twice.
            let near = Set(marks.compactMap { m in all.filter { abs($0 - m) < Detector.usable }.min { abs($0 - m) < abs($1 - m) } })
            return all.filter(near.contains)
        }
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
        onlyMarks = try c.decodeIfPresent(Bool.self, forKey: .onlyMarks) ?? onlyMarks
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
    /// The sound stays open for half a second after each transmission.
    static let tail = 0.5
    /// Seconds of silence after which the next sound counts as another transmission. A carrier goes off in between,
    /// but with single sideband there is nothing to receive whenever somebody takes a breath.
    var gap = 0.0
    private var times = 0, taken = (times: 0, seconds: 0.0)
    /// How many transmissions there were, and their seconds, since this was asked last.
    mutating func take() -> (times: Int, seconds: Double) {
        let seconds = max(taken.seconds, openFor - Double(parts > 0 ? times : 0) * Self.tail)
        defer { taken = (times, seconds) }
        return (times - taken.times, seconds - taken.seconds)
    }

    /// One block of sound, 10 ms. Returns the length of the pause that has just ended.
    mutating func add(open: Bool) -> Double? {
        guard open else { closedFor += 0.01; return nil }
        var pause: Double?
        if closedFor > 0 || parts == 0 { parts += 1; if times == 0 || closedFor > gap { times += 1 }; paused += closedFor; pause = closedFor; stretch = 0 }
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

/// What sounds like several conversations at once may be one wide noise, or one strong transmitter that spills over.
/// Then the strength of all of them goes up and down together, which that of separate conversations never does.
enum Twins {
    /// One value every 10 ms. All end at the same moment.
    struct Channel { var hz: Double, snr: Float, levels: [Float]; var copies: [Double] = [] }
    enum Kind: Equatable { case alone, copy(of: Int), noise }
    static let alike: Float = 0.45, length = 500

    static func judge(_ all: [Channel]) -> [Kind] {
        let shapes = all.map { $0.levels.count >= length ? shape($0.levels.suffix(length)) : nil }
        var group = Array(all.indices)
        for i in all.indices { for j in 0..<i {
            guard let a = shapes[i], let b = shapes[j], vDSP.dot(a, b) / Float(length) > alike else { continue }
            let old = group[i], new = group[j]
            for k in group.indices where group[k] == old { group[k] = new }
        } }
        return all.indices.map { i in
            let mine = all.indices.filter { group[$0] == group[i] }, places = mine.flatMap { [all[$0].hz] + all[$0].copies }
            let ranked = mine.sorted { all[$0].snr > all[$1].snr }
            // A strong transmitter towers above what it spills. Noise is about as strong everywhere.
            let towers = ranked.count > 1 && all[ranked[0]].snr - all[ranked[1]].snr > 25
            if places.count >= 3, places.max()! - places.min()! >= 50_000, !towers { return .noise }
            return ranked[0] == i ? .alone : .copy(of: ranked[0])
        }
    }
    /// How the strength changes from moment to moment, without slow fading, and with jumps of the receiver's gain cut to size.
    private static func shape(_ levels: ArraySlice<Float>) -> [Float] {
        let l = levels.map { log(max($0, 1e-20)) }, reach = 25
        var sums: [Float] = [0]
        for x in l { sums.append(sums.last! + x - l[0]) }
        var out = l.indices.map { i in let a = max(0, i - reach), b = min(l.count, i + reach + 1); return l[i] - l[0] - (sums[b] - sums[a]) / Float(b - a) }
        let limit = 2.5 * vDSP.rootMeanSquare(out)
        out = out.map { max(-limit, min(limit, $0)) }
        return vDSP.multiply(1 / max(vDSP.rootMeanSquare(out), 1e-9), out)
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
    /// Strength, every 10 ms, for the last seconds.
    private(set) var levels: [Float] = []
    /// Other frequencies that turned out to hold the same.
    var copies: [Double] = []
    /// Samples given to the detector, and the silences put into the sound between them.
    private var heard = 0, put = 0, pauses: [(at: Int, length: Int)] = []

    init(_ tap: LoopTap, at time: Date, _ patience: Patience = Patience()) {
        self.tap = tap; began = time; self.patience = patience
        tap.hears = { [unowned self] in heard += $0.count; detector.add($0) }
        if tap.signal.mode == .usb || tap.signal.mode == .lsb { course.gap = 1.5 }
    }

    func process(_ x: IQ, noise: Float, at time: Date) {
        _ = tap.process(x, noise: noise, at: time)
        levels.append(tap.demodulator.power)
        if levels.count > 2 * Twins.length { levels.removeFirst(Twins.length) }
        if getsPicture { hadPicture = true }
        if let pause = course.add(open: tap.open) { if pause > 1 { tap.pause(0.35); pauses.append((heard, Int(0.35 * LoopStore.rate))) } }
        else if course.parts > 0, abs(course.closedFor - 0.2) < 0.005 { detector.settle() }
    }
    /// Digital voice can't be played, so it's never kept, whatever it sounds like.
    var speaks: Bool { detector.talks && tap.ear?.heard == nil }

    /// The parts of the sound worth keeping, as sample numbers: where somebody speaks, and a little before and after.
    /// A carrier that stays on, or a noise on the same frequency, can keep the sound open for minutes after the last word.
    var worthKeeping: [Range<Int>] {
        detector.wait()
        let from = Double(put) / LoopStore.rate
        let parts = Self.around(detector.words.filter { $0 >= from - 0.75 }.map { $0 - from }, of: Double(heard - put) / LoopStore.rate)
        func place(_ s: Double) -> Int { let n = Int(s * LoopStore.rate); return n + pauses.reduce(0) { $1.at - put < n ? $0 + $1.length : $0 } }
        return parts.map { place($0.lowerBound)..<place($0.upperBound) }
    }
    /// In seconds. Everything, if cutting wouldn't save much.
    static func around(_ words: [Double], of total: Double) -> [Range<Double>] {
        var out: [Range<Double>] = []
        for w in words {
            let a = max(0, w - 2), b = min(total, w + 3.5)
            guard a < b else { continue }
            if let l = out.last, a - l.upperBound < 4 { out[out.count - 1] = l.lowerBound..<max(b, l.upperBound) } else { out.append(a..<b) }
        }
        return out.isEmpty || total - out.reduce(0, { $0 + $1.upperBound - $1.lowerBound }) < 6 ? [0..<total] : out
    }
    var isEndless: Bool { course.isEndless(patience) }
    func takeCount() -> (times: Int, seconds: Double) { course.take() }
    func restart(at time: Date) { began = time; course.restart(); put = heard; pauses = [] }

    enum Verdict { case stay, finished, pointless }
    var verdict: Verdict {
        if getsPicture { return .stay }
        if detector.mayTalk { return course.isOver(patience, wordless: detector.wordless) ? .finished : .stay }
        return course.closedFor > 2.5 || course.openFor > 5 && detector.result.judged >= 2 || course.openFor > 9 ? .pointless : .stay
    }
}
