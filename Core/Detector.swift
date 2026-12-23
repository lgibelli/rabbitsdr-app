import Foundation

/// Something heard at one frequency.
struct Signal: Identifiable, Codable, Equatable {
    /// Made by `id(_:_:)`, except for what was tuned to by hand and for the stations of a DAB block.
    var id: String
    /// The same within 50 Hz, which is as well as a frequency is measured.
    static func id(_ hz: Double, _ mode: Mode) -> String { "\(Int((hz / 100).rounded()))-\(mode.rawValue)" }
    var hz: Double
    var mode: Mode
    var name: String
    var band: String
    var category: Category
    /// Strength above the noise in the same stretch of spectrum, dB.
    var snr: Float
    var firstSeen: Date
    var lastSeen: Date
    var times = 1
    /// A bare carrier: nothing to hear, often interference made by electronics nearby or the receiver.
    var bare = false
    /// Made by the receiver itself.
    var own: Bool?
    var loop: Loop?
    /// What the transmission itself says it is: a station's name, a beacon's identifier.
    var station: String?
    /// Digital voice, which the app recognises but can't play.
    var digital: DigitalVoice.Kind?
    /// Whether `mode` was heard on the air rather than taken from the band plan. Only CB radio, which can be either AM or FM.
    var modeHeard: Bool?
    /// How it's heard, as the app says it. On CB radio, until a voice has shown whether it's AM or FM, that is a question.
    var modeTitle: String { category == .cb && modeHeard != true && (mode == .am || mode == .nfm) ? "FM or AM?" : mode.title }
    /// The latest text it sent, and when that was. Something may be on the air again later without anything readable in it.
    var text: String? { didSet { said = text == nil ? nil : Date() } }
    private(set) var said: Date?
    /// A snapshot is different from a new message event, which may repeat the same text.
    mutating func learnText(_ snapshot: String) {
        if snapshot != text { text = snapshot }
    }
    /// FM only: names received so far. Some stations scroll messages through the name field,
    /// so the name is the one that keeps coming back.
    var names: [String: Int]?
    /// FM only: kind of programme, traffic news, other frequencies.
    var about: StationInfo?
    /// DAB only: the name of the block, and its stations.
    var ensemble: Ensemble?
    /// DAB only: which of the block's stations this row is. The block itself has none.
    var service: UInt32?
    /// Aircraft navigation only: where the receiver is, as seen from there, when it was measured last.
    var guidance: Guidance?
    /// When that was.
    var guided: Date?
    /// Whether a recording is from the visit in which the direction was measured. If not, the beacon may not be in it at all.
    func isGuided(in loop: Loop) -> Bool { guided.map { $0 > loop.recorded.addingTimeInterval(-loop.seconds - 15) && $0 < loop.recorded.addingTimeInterval(15) } ?? false }
    /// The same for signals saved by an earlier version, which kept only the sentence in the list.
    var direction: Guidance? {
        guidance ?? text?.firstMatch(of: /^You are .* of this beacon \((\d{1,3})°\)$/).flatMap { Double($0.1) }.map { .bearing($0, spread: 0, turn: .init()) }
    }

    mutating func heard(names new: [String: Int]) {
        guard !new.isEmpty else { return }
        let all = (names ?? [:]).merging(new, uniquingKeysWith: +)
        // Phone numbers, addresses and half sentences are not names.
        func score(_ e: (key: String, value: Int)) -> Int {
            let odd = e.key.contains { ".,:;@-/!?".contains($0) } || e.key.filter(\.isNumber).count > 2
            return odd ? e.value : e.value * 4
        }
        let ranked = all.sorted { (score($0), $0.key) > (score($1), $1.key) }
        names = Dictionary(uniqueKeysWithValues: ranked.prefix(40).map { ($0.key, $0.value) })
        if let best = ranked.first, best.value >= 2 { station = best.key }
    }

    struct Loop: Codable, Equatable {
        var recorded: Date; var seconds: Double
        /// The name of a beacon, if it can be heard in there.
        var name: String?
    }
    var playable: Bool { mode != .none && (mode != .dab || DABSound.isPossible) }
    /// In the FM band, where stations play all day. Nothing there is recorded, whatever it is listened to as: Tune In plays it live.
    var isFMRadio: Bool { (87.5e6..<108e6).contains(hz) }
    /// One station of a DAB block. Like FM radio it plays all day, so it isn't recorded either.
    var isDABStation: Bool { service != nil }
    /// What a DAB row's station was last read as.
    var dabStation: Ensemble.Station? { service.flatMap { id in ensemble?.stations.first { $0.id == id } } }
    /// How it is listed: a DAB block whose stations have been read, as a row for each station; anything else as itself.
    /// The rows are made afresh from the block, so they are never saved and the scanner never sees them.
    var rows: [Signal] {
        guard band == Detector.dabBand, service == nil, let e = ensemble, !e.stations.isEmpty else { return [self] }
        return e.stations.map { station in
            var r = self
            r.id = "\(id)#\(station.id)"
            r.service = station.id
            r.station = station.name
            // Only DAB+ can be played. The old DAB, and a station whose kind isn't known yet, can't.
            r.mode = station.plus == true ? .dab : .none
            r.loop = nil
            r.text = station.nowPlaying
            r.said = said
            return r
        }
    }
    /// There is something to hear or to read, or at least it is known what it is. The rest is mostly interference.
    var hasContent: Bool { own != true && (loop != nil || text != nil || station != nil || !bare && !name.isEmpty && name != band) }
    /// On the air now, and found more than once. It may still get its recording.
    func isHere(now: Date = Date()) -> Bool { !bare && times > 1 && now.timeIntervalSince(lastSeen) < 600 }
    /// Being in a satellite band doesn't make something a satellite.
    var title: String {
        if category == .cb, name == band, let n = BandPlan.channelCB(hz) { return "\(name), channel \(n)" }
        guard category == .satellite, name == band, station == nil, text == nil else { return name }
        return "Unknown, in the \(band.prefix(1).lowercased())\(band.dropFirst(1)) band".replacingOccurrences(of: "satellites band", with: "satellite band")
    }
    /// The id of whatever somebody tuned to by hand.
    static let byHand = "manual"
    var isByHand: Bool { id == Self.byHand }
    /// What was received from it is kept under this. All that somebody tunes to by hand has the same `id`, wherever it is.
    var key: String { isByHand ? "\(id) \(Int(hz.rounded()))" : id }
    /// People may talk on it, so keeping its sound records a conversation. Broadcasts, beacons, data and pictures don't
    /// count. Something unidentified that sounds like a voice does: it may be a baby monitor or a cordless phone.
    var carriesTalk: Bool {
        guard ChatterPlan.talks(mode), !isOnlyText else { return false }
        switch category {
        case .radio, .beacon, .digital, .image: return false
        case .satellite: return BandPlan.band(at: hz).flatMap(ChatterPlan.place) != nil
        case .ham, .cb, .aircraft, .other: return true
        }
    }
    /// Nothing but short texts that the app reads: FT8, FT4, JS8, WSPR, packet radio and ACARS. Their sound isn't worth keeping.
    var isOnlyText: Bool { BandPlan.landmark(near: hz).map { ($0.isText || $0.isMap) && $0.mode == mode } ?? false }
}

struct Detection {
    var hz: Double, mode: Mode, name: String, band: String, category: Category, snr: Float, bare: Bool, tolerance: Double
    /// It comes from the receiver itself.
    var own = false
}

/// A switching power supply sends narrow lines at equal distances, its switching frequency, up to hundreds of megahertz.
/// The lines wander, so each look would find other signals that don't exist. Their even spacing gives them away.
enum Comb {
    /// Switching frequencies that show at least four lines in a window, Hz.
    private static let spacings = 40_000.0...226_000, reach = 340_000.0
    /// Lines of such devices, as offsets from the middle of the window in Hz, with their strength. Stations sit at equal
    /// distances too, but on their channels, which `isChannel` knows by the same offset.
    static func lines(_ s: [Float], isChannel: (Double) -> Bool) -> [(hz: Double, level: Float)] {
        let n = s.count, bin = Rate.radio / Double(n), first = Int(Double(n) / 2 - reach / bin), last = n - first
        // Narrow peaks well above what is around them, at most one within 3 kHz. Voices are wider.
        let block = Int(12_000 / bin)
        let usual = stride(from: first, to: last, by: block).map { i -> Float in let p = s[i..<min(last, i + block)].sorted(); return p[p.count / 2] }
        func around(_ i: Int) -> Float { let k = (i - first) / block; return usual[max(0, k - 1)...min(usual.count - 1, k + 1)].min()! }
        let aside = Int(900 / bin)
        func isNarrow(_ i: Int) -> Bool { [i - aside, i + aside].allSatisfy { 4 * (s[$0 - 1] + s[$0] + s[$0 + 1]) / 3 < s[i] } }
        var peaks: [(hz: Double, level: Float)] = []
        for i in first + 2..<last - 2 where s[i] > 6 * around(i) && s[i] >= s[i - 1] && s[i] > s[i + 1] && isNarrow(i) {
            let sides = Double(s[i + 1] - s[i - 1]) / Double(s[i - 1] + s[i] + s[i + 1]), p = (hz: (Double(i - n / 2) + sides) * bin, level: s[i])
            if let l = peaks.last, p.hz - l.hz < 3_000 { if p.level > l.level { peaks[peaks.count - 1] = p } } else { peaks.append(p) }
        }
        guard (4...60).contains(peaks.count) else { return [] }
        func peak(_ hz: Double) -> Int? { peaks.indices.min { abs(peaks[$0].hz - hz) < abs(peaks[$1].hz - hz) }.flatMap { abs(peaks[$0].hz - hz) < 2.5 * bin ? $0 : nil } }
        // Among many stations some are at equal distances by chance. This is how often, for so many lines at so many places.
        let match = Double(peaks.count) * 5 * bin / (2 * reach)
        let pairs = Double(peaks.indices.reduce(0) { n, i in n + peaks[(i + 1)...].count { spacings.contains($0.hz - peaks[i].hz) } })
        func chance(_ lines: Int, of places: Int) -> Double { pairs * pow(match, Double(lines - 2)) * (lines < places ? Double(places) : 1) }
        var combs: [Set<Int>] = []
        for i in peaks.indices { for j in peaks.indices where j > i && spacings.contains(peaks[j].hz - peaks[i].hz) {
            if combs.contains(where: { $0.contains(i) && $0.contains(j) }) { continue }
            let step = peaks[j].hz - peaks[i].hz
            var found: Set = [i, j], places = 2
            for side in [-1.0, 1] {
                // Each line found makes the spacing more precise.
                var at = side < 0 ? i : j, far = 1.0
                while true {
                    let next = peaks[at].hz + side * step * far
                    guard abs(next) < reach - 1_000 else { break }
                    places += 1
                    if let k = peak(next) { found.insert(k); at = k; far = 1 } else { far += 1; if far > 2 { break } }
                }
            }
            if found.count >= 4, found.count >= places - 1, chance(found.count, of: places) < 0.05, found.count(where: { !isChannel(peaks[$0].hz) }) > found.count / 4 { combs.append(found) }
        } }
        return combs.flatMap { c -> [(hz: Double, level: Float)] in
            // Often every other line is stronger. A station that happens to be on a line is stronger than all the others.
            let most = 3 * c.map { peaks[$0].level }.sorted()[c.count - 2]
            return c.map { peaks[$0] }.filter { $0.level <= most }
        }
    }
    /// The spectrum with those lines filled up with what is around them.
    static func without(_ s: [Float], isChannel: (Double) -> Bool) -> [Float] {
        let found = lines(s, isChannel: isChannel)
        guard !found.isEmpty else { return s }
        let n = s.count, bin = Rate.radio / Double(n), far = Int(6_000 / bin)
        var out = s
        for l in found {
            let at = n / 2 + Int((l.hz / bin).rounded()), near = s[max(0, at - 4 * far)...min(n - 1, at + 4 * far)].sorted(), usual = near[near.count / 2]
            for side in [-1, 1] {
                var i = at
                while (0..<n).contains(i), abs(i - at) <= far, s[i] > 1.6 * usual || abs(i - at) < 3 { out[i] = usual; i += side }
            }
        }
        return out
    }
}

/// Finds signals in the averaged spectrum of one receiver window.
struct Detector {
    static let usable = 300_000.0   // either side of the centre, clear of the filter edges

    let spectrum: [Float]
    let centre: Double
    let floor: Float
    private let bin: Double

    private let crystal: Double?

    init(spectrum: [Float], centre: Double, knownFloor: Float? = nil, crystal: Double? = nil) {
        self.crystal = crystal
        let edges = centre - Detector.usable...centre + Detector.usable
        let isFull = BandPlan.bands.contains { $0.category == .radio && $0.range.overlaps(edges) }
        self.spectrum = isFull ? spectrum : Comb.without(spectrum) { offset in
            BandPlan.bands.contains { b in
                let hz = centre + offset
                guard b.raster > 0, b.range.contains(hz) else { return false }
                return abs(((hz - b.origin) / b.raster).rounded() * b.raster + b.origin - hz) < 400
            }
        }
        self.centre = centre
        bin = Rate.radio / Double(spectrum.count)
        let measured = Detector.quietLevel(spectrum)
        floor = min(measured, knownFloor ?? measured)
    }

    /// Noise per bin: the 15th percentile, so that even a crowded window is judged by its gaps.
    static func quietLevel(_ s: [Float]) -> Float {
        let n = s.count, edge = n / 10
        let sorted = s[edge..<(n - edge)].sorted()
        return max(sorted[sorted.count * 15 / 100], 1e-18)
    }

    private func index(_ hz: Double) -> Int { Int(((hz - centre) / bin).rounded()) + spectrum.count / 2 }
    private func frequency(_ i: Int) -> Double { centre + Double(i - spectrum.count / 2) * bin }

    private func mean(_ hz: Double, width: Double) -> Float {
        let a = max(0, index(hz - width / 2)), b = min(spectrum.count - 1, index(hz + width / 2))
        guard a <= b else { return 0 }
        return spectrum[a...b].reduce(0, +) / Float(b - a + 1)
    }

    private func peak(_ hz: Double, within: Double) -> (hz: Double, level: Float) {
        let a = max(0, index(hz - within)), b = min(spectrum.count - 1, index(hz + within))
        guard a <= b, let i = (a...b).max(by: { spectrum[$0] < spectrum[$1] }) else { return (hz, 0) }
        return (frequency(i), spectrum[i])
    }

    /// Frequency of a narrow peak, finer than one bin.
    private func centroid(_ hz: Double) -> Double {
        let i = index(hz), near = max(0, i - 2)...min(spectrum.count - 1, i + 2)
        let total = near.reduce(0.0) { $0 + Double(spectrum[$1]) }
        return near.reduce(0.0) { $0 + Double(spectrum[$1]) * frequency($1) } / max(total, 1e-30)
    }

    func find() -> [Detection] { heard().map(owned) }

    /// The receiver counts every frequency in turns of its own crystal, so a multiple of it shows up at exactly the right place,
    /// however wrong the crystal is. With a voice or data on it, it's somebody else. Among the beacons for aircraft, only their
    /// name tells.
    private func owned(_ d: Detection) -> Detection {
        guard let crystal, d.hz > crystal / 2, abs(d.hz - (d.hz / crystal).rounded() * crystal) <= 300, d.bare || d.mode == .cw || isTone(d.hz), !(108e6...117.975e6).contains(d.hz) else { return d }
        var d = d
        d.own = true; d.bare = true; d.name = "Made by the receiver itself"; d.category = .other
        return d
    }

    /// Nearly all of the power within 8 kHz sits in one spot, not counting the noise.
    private func isTone(_ hz: Double) -> Bool {
        let noise = min(mean(hz - 12_000, width: 6_000), mean(hz + 12_000, width: 6_000)), all = (mean(hz, width: 8_000) - noise) * Float(8_000 / bin)
        return all > 0 && (peak(hz, within: 400).level - noise) * Spectrum.noiseBandwidth > 0.6 * all
    }

    private func heard() -> [Detection] {
        let lo = centre - Detector.usable, hi = centre + Detector.usable
        var out: [Detection] = []
        for band in BandPlan.bands where band.range.upperBound > lo && band.range.lowerBound < hi {
            let a = max(lo, band.range.lowerBound), b = min(hi, band.range.upperBound)
            if band.mode == .none { out += dab() }
            else if band.raster > 0 { out += channels(band, a, b) }
            else { out += free(band, a, b) }
        }
        // Time signals and the like outside any listed band.
        for m in BandPlan.landmarks where m.hz >= lo && m.hz < hi && BandPlan.band(at: m.hz) == nil {
            let p = peak(m.hz, within: 300)
            if dB(p.level / floor) > 12 { out.append(make(m.hz, dB(p.level / floor), nil, m, bare: false, tolerance: 500)) }
        }
        return out
    }

    private func make(_ hz: Double, _ snr: Float, _ band: Band?, _ mark: BandPlan.Landmark?, bare: Bool, tolerance: Double) -> Detection {
        if let mark, mark.needsProof {
            return Detection(hz: mark.hz, mode: mark.mode, name: "Noise, or \(mark.name)", band: band?.name ?? "Time signals", category: .other, snr: snr, bare: bare, tolerance: tolerance)
        }
        return Detection(hz: mark?.hz ?? hz, mode: mark?.mode ?? band?.mode ?? .am, name: mark?.name ?? band?.name ?? "Unknown",
                  band: band?.name ?? "Time signals", category: bare && mark == nil ? .other : mark?.category ?? band?.category ?? .other,
                  snr: snr, bare: bare, tolerance: tolerance)
    }

    /// Wide noise, or a floor that has risen since the last look, lifts everything at once. A transmitter stands out from
    /// the lowest spot near it, on both sides: where noise begins, one side is quiet. Even in a full band there are gaps.
    private func standsOut(_ hz: Double, _ level: Float, by times: Float) -> Bool {
        [-1.0, 1].allSatisfy { side in
            let spots = stride(from: 9_000.0, through: 50_000, by: 1_000).map { hz + side * $0 }.filter { abs($0 - centre) < Self.usable + 50_000 }
            return spots.contains { level > times * mean($0, width: 1_500) }
        }
    }

    private func channels(_ band: Band, _ a: Double, _ b: Double) -> [Detection] {
        let first = ((a - band.origin) / band.raster).rounded(.up), last = ((b - band.origin) / band.raster).rounded(.down)
        guard first <= last else { return [] }
        var out: [Detection] = []
        for k in stride(from: first, through: last, by: 1) {
            let hz = band.origin + k * band.raster
            let mark = BandPlan.landmark(near: hz)
            switch band.mode {
            case .wfm:
                let level = mean(hz, width: 120_000)
                let neighbours = max(mean(hz - band.raster, width: 120_000), mean(hz + band.raster, width: 120_000))
                let snr = dB(level / floor)
                if snr > 9, level >= neighbours { out.append(make(hz, snr, band, mark, bare: false, tolerance: 60_000)) }
            case .am:
                let p = peak(hz, within: min(band.raster / 2, 2_500))
                let snr = dB(p.level / floor)
                guard snr > 13, abs(p.hz - hz) <= min(band.raster / 2, 1_500) else { continue }
                // In broadcast bands the stations overlap, so there may be no gap.
                guard band.category == .radio || standsOut(hz, p.level, by: 8) else { continue }
                // Ignore the sidebands of a stronger neighbour.
                if peak(hz, within: band.raster).level > p.level * 30 { continue }
                let side = max(mean(hz - 1_600, width: 2_000), mean(hz + 1_600, width: 2_000))
                // Harmonics of clocks in nearby electronics land on whole megahertz, but not exactly:
                // on the test receiver they were 330 to 730 Hz off, real stations within 50 Hz.
                let clock = band.category == .aircraft && abs(hz - (hz / 1e6).rounded() * 1e6) < 1 && abs(centroid(p.hz) - hz) > 200
                out.append(make(hz, snr, band, mark, bare: clock || dB(side / floor) < 1.5, tolerance: band.raster / 2))
            default:
                let level = mean(hz, width: 8_000), snr = dB(level / floor)
                let neighbours = max(mean(hz - band.raster, width: 8_000), mean(hz + band.raster, width: 8_000))
                guard snr > 6, level >= neighbours, standsOut(hz, level, by: 2.5) else { continue }
                // Almost all power in one spot means an unmodulated carrier.
                let p = peak(hz, within: 4_000)
                let share = p.level * Spectrum.noiseBandwidth / (level * Float(8_000 / bin))
                out.append(make(hz, snr, band, mark, bare: share > 0.8, tolerance: band.raster / 2))
            }
        }
        return out
    }

    /// Bands without channels: group neighbouring strong bins into one signal.
    private func free(_ band: Band, _ a: Double, _ b: Double) -> [Detection] {
        var out: [Detection] = [], bumps: [(from: Double, to: Double, snr: Float)] = [], calls: [Double: Int] = [:]
        var taken = Set<Double>()
        let limit = floor * 8, gap = Int(600 / bin)
        var i = max(0, index(a))
        let end = min(spectrum.count - 1, index(b) - 1)
        while i <= end {
            guard spectrum[i] > limit else { i += 1; continue }
            var last = i, j = i
            while j <= end, j - last <= gap { if spectrum[j] > limit { last = j }; j += 1 }
            let from = frequency(i), to = frequency(last), top = spectrum[i...last].max()!
            let width = to - from, snr = dB(top / floor), middle = (from + to) / 2
            i = last + 1
            bumps.append((from, to, snr))
            if let mark = BandPlan.landmark(near: middle) {
                // A bump in the noise could be anything. The scanner looks for satellites itself, by their structure.
                if mark.mode == .lrpt { continue }
                if mark.name == "Olivia", calls[mark.hz].map({ bumps[$0].snr < snr }) ?? true { calls[mark.hz] = bumps.count - 1 }
                if taken.insert(mark.hz).inserted { out.append(make(mark.hz, snr, band, mark, bare: false, tolerance: 500)) }
                continue
            }
            guard snr > 11 else { continue }
            var d: Detection
            if BandPlan.morse.contains(where: { $0.contains(middle) }) {
                // Hard keying spreads, but the tone itself stays the strongest spot.
                let tone = centroid(peak(middle, within: width / 2 + bin).hz)
                d = make((tone / 10).rounded() * 10, snr, band, nil, bare: false, tolerance: 150)
                d.mode = .cw
            } else if band.mode == .usb || band.mode == .lsb, width > 700 {
                // Voice has no carrier; the suppressed carrier sits just beyond the edge.
                let dial = band.mode == .usb ? from - 250 : to + 250
                d = make((dial / 100).rounded() * 100, snr, band, nil, bare: false, tolerance: 1_500)
            } else {
                d = make((middle / 100).rounded() * 100, snr, band, nil, bare: false, tolerance: 400)
                if band.mode != .nfm, band.category != .beacon { d.mode = .cw }
                // Long wave is full of interference, so this counts as a beacon only once it has identified itself.
                if band.category == .beacon { d.category = .other }
            }
            out.append(d)
        }
        // A voice or data signal that starts or stops abruptly spills over, far weaker than itself. Morse stations
        // do sit this close together.
        // Olivia is called right below FT8, so there it matters where the signals themselves are. Whoever calls does so for
        // minutes, and is seen when FT8 pauses.
        return out.filter { d in
            if d.mode == .usb, let call = calls[d.hz].map({ bumps[$0] }), bumps.contains(where: { $0.snr > call.snr + 20 && $0.from < call.to + 3_000 && $0.to > call.from - 3_000 }) { return false }
            return !out.contains { $0.mode != .cw && $0.snr > d.snr + 20 && abs($0.hz - d.hz) < 1_500 }
        }
    }

    static let dabBand = "DAB digital radio"
    /// DAB fills 1.536 MHz evenly, so its level alone looks like a raised noise floor. What gives a
    /// block away is the narrow empty gap that separates it from the next one.
    private func dab() -> [Detection] {
        let reach = 370_000.0
        return BandPlan.dabBlocks.compactMap { block in
            let contrast = [-1.0, 1.0].compactMap { side -> Float? in
                let gap = block.hz + side * 856_000, inside = gap - side * 140_000
                guard abs(gap - centre) < reach - 40_000, abs(inside - centre) < reach - 30_000 else { return nil }
                return dB(mean(inside, width: 60_000) / mean(gap, width: 80_000))
            }.max()
            guard let contrast, contrast > 5 else { return nil }
            return Detection(hz: block.hz, mode: .none, name: "DAB block \(block.name)", band: Self.dabBand,
                             category: .radio, snr: contrast, bare: false, tolerance: 100_000)
        }
    }
}

extension Sequence<Signal> {
    /// The signal somebody means who tunes to `hz`. Voices and Morse code are tuned in steps of 50 Hz,
    /// so there another signal has to be nearer than that, or the steps would have no effect.
    func nearest(to hz: Double, _ mode: Mode) -> Signal? {
        let reach = [.usb, .lsb, .cw].contains(mode) ? 25.0 : 300
        return filter { $0.mode == mode && $0.playable && !$0.isByHand && abs($0.hz - hz) < reach }.min { abs($0.hz - hz) < abs($1.hz - hz) }
    }
}
