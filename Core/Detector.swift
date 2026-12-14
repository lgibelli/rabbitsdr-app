import Foundation

/// Something heard at one frequency.
struct Signal: Identifiable, Codable, Equatable {
    var id: String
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
    var loop: Loop?
    /// What the transmission itself says it is: a station's name, a beacon's identifier.
    var station: String?
    /// The latest text it sent.
    var text: String?
    /// FM only: names received so far. Some stations scroll messages through the name field,
    /// so the name is the one that keeps coming back.
    var names: [String: Int]?
    /// FM only: kind of programme, traffic news, other frequencies.
    var about: StationInfo?
    /// Aircraft navigation only: where the receiver is, as seen from there, when it was measured last.
    var guidance: Guidance?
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
    var playable: Bool { mode != .none }
    /// There is something to hear or to read, or at least it is known what it is. The rest is mostly interference.
    var hasContent: Bool { loop != nil || text != nil || station != nil || !bare && !name.isEmpty && name != band }
    /// On the air now, and found more than once. It may still get its recording.
    func isHere(now: Date = Date()) -> Bool { !bare && times > 1 && now.timeIntervalSince(lastSeen) < 600 }
    /// Being in a satellite band doesn't make something a satellite.
    var title: String {
        guard category == .satellite, name == band, station == nil, text == nil else { return name }
        return "Unknown, in the \(band.prefix(1).lowercased())\(band.dropFirst(1)) band".replacingOccurrences(of: "satellites band", with: "satellite band")
    }
    /// The id of whatever somebody tuned to by hand.
    static let byHand = "manual"
    var isByHand: Bool { id == Self.byHand }
    /// Nothing but short texts that the app reads: FT8, FT4, packet radio and ACARS. Their sound isn't worth keeping.
    var isOnlyText: Bool { BandPlan.landmark(near: hz).map { $0.isText && $0.mode == mode } ?? false }
}

struct Detection {
    var hz: Double, mode: Mode, name: String, band: String, category: Category, snr: Float, bare: Bool, tolerance: Double
}

/// Finds signals in the averaged spectrum of one receiver window.
struct Detector {
    static let usable = 300_000.0   // either side of the centre, clear of the filter edges

    let spectrum: [Float]
    let centre: Double
    let floor: Float
    private let bin: Double

    init(spectrum: [Float], centre: Double, knownFloor: Float? = nil) {
        self.spectrum = spectrum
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

    func find() -> [Detection] {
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
                guard snr > 6, level >= neighbours else { continue }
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
        var out: [Detection] = []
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
            if let mark = BandPlan.landmark(near: middle) {
                // A bump in the noise could be anything. The scanner looks for satellites itself, by their structure.
                if mark.mode == .lrpt { continue }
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
        return out.filter { d in !out.contains { $0.mode != .cw && $0.snr > d.snr + 20 && abs($0.hz - d.hz) < 1_500 } }
    }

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
            return Detection(hz: block.hz, mode: .none, name: "DAB block \(block.name)", band: "DAB digital radio",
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
