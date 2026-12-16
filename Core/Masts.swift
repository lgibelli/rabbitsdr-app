import Foundation

/// Phone masts, seen by the shape of what they send and not read. Each mast sends without pause towards the phones, on
/// carriers whose width says what they are: a flat block 5 to 20 MHz wide is LTE or 5G, a block of about 3.9 MHz is 3G,
/// and a narrow one of 0.2 MHz is GSM. Reading which network or which mast a carrier belongs to is patented until 2028,
/// so the app only measures how much arrives where.
enum Masts {
    /// Where masts send towards phones, among what an RTL-SDR reaches. It stops at 1766 MHz, below 1800, 2100 and 2600 MHz.
    struct Band: Equatable, Identifiable {
        let number: Int, range: ClosedRange<Double>, name: String
        var id: Int { number }
    }
    static let bands: [Band] = [
        .init(number: 28, range: 758e6...788e6, name: "700 MHz"),
        .init(number: 20, range: 791e6...821e6, name: "800 MHz"),
        .init(number: 8, range: 925e6...960e6, name: "900 MHz"),
        .init(number: 32, range: 1_452e6...1_496e6, name: "1500 MHz, only towards phones"),
    ]
    /// What is measured in one go, with some room on each side so that the noise between carriers is seen too. The first
    /// holds two bands with a gap of 3 MHz between them.
    static let ranges: [ClosedRange<Double>] = [755e6...824e6, 922e6...963e6, 1_449e6...1_499e6]

    /// Fine enough to tell a 3G carrier from a 5 MHz LTE one, which differ by 0.6 MHz: 24 kHz.
    static let size = 32
    static var bin: Double { Rate.radio / Double(size) }
    /// Each step takes the middle 25 bins, 600 kHz, clear of the edges of what the receiver lets through.
    static let side = 12
    /// A gain that doesn't change from one step to the next, so that the steps can be joined. Not the most sensitive one:
    /// a mast nearby would overload the receiver.
    static let reach = Reach.all[1]

    /// One range, as measured: dB above the noise for each bin from the start, and what was found in it.
    struct Sweep: Equatable, Identifiable {
        let start: Double, bin: Double
        let levels: [Float]
        let time: Date
        let carriers: [Carrier]
        var id: Double { start }
        var end: Double { start + Double(levels.count) * bin }
        func hz(_ i: Double) -> Double { start + (i + 0.5) * bin }
        var bands: [Band] { Masts.bands.filter { $0.range.lowerBound >= start && $0.range.upperBound <= end } }
    }

    struct Carrier: Equatable, Identifiable {
        enum Kind: Equatable { case lte, umts, gsm, other }
        let low: Double, high: Double
        /// dB above the noise, in the middle of the carrier.
        let level: Float
        let kind: Kind
        /// For LTE or 5G, the width of the channel it was given, in MHz, of which it fills about nine tenths.
        let channel: Double?
        let band: Int
        var id: Double { low }
        var centre: Double { (low + high) / 2 }
        var width: Double { high - low }

        var name: String {
            switch kind {
            case .lte: "LTE or 5G"
            case .umts: "3G"
            case .gsm: "GSM"
            case .other: "Something else"
            }
        }
        var about: String {
            switch kind {
            case .lte: "A \(Masts.megahertz(channel ?? width)) MHz channel"
            case .umts: "Probably 3G, UMTS: a carrier 3.84 MHz wide"
            case .gsm: width < 0.3e6 ? "A carrier of GSM, the 2G network" : "Carriers of GSM, the 2G network, side by side"
            case .other: "\(Masts.megahertz(width / 1e6)) MHz wide, no shape a phone network uses"
            }
        }
    }
    static func megahertz(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(v.rounded() == v ? 0 : 1))) }

    // MARK: Measuring

    enum Outcome { case measured(Sweep), stopped, gone }

    /// Steps through a range 600 kHz at a time, at a fixed gain where the receiver allows it, and joins the steps.
    static func measure(_ range: ClosedRange<Double>, with source: RadioSource, until stop: () -> Bool) -> Outcome {
        let fft = Spectrum(size), step = Double(2 * side + 1) * bin
        var levels: [Float] = []
        var centre = range.lowerBound + (Double(side) + 0.5) * bin
        while centre - (Double(side) + 0.5) * bin < range.upperBound {
            if stop() { return .stopped }
            source.tune(centre)
            _ = source.turn(to: reach)
            var x = IQ()
            for _ in 0..<3 { guard let b = source.read() else { return .gone }; x.re += b.re; x.im += b.im }
            let p = fft.power(x), mid = size / 2
            var row = (-side...side).map { k in dB(p[mid + k]) }
            // The receiver's own leftover at its centre isn't part of what arrives.
            row[side] = (row[side - 1] + row[side + 1]) / 2
            levels += row
            centre += step
        }
        let floor = noise(levels)
        let above = levels.map { $0 - floor }
        return .measured(Sweep(start: range.lowerBound, bin: bin, levels: above, time: Date(), carriers: carriers(above, start: range.lowerBound, bin: bin)))
    }

    /// Bands are often full from end to end, so the noise is what the quietest twentieth of the range shows.
    static func noise(_ levels: [Float]) -> Float {
        let sorted = levels.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 20]
    }

    // MARK: Finding carriers

    /// The carriers in a joined range: stretches more than 6 dB above the noise, measured 6 dB below their middle,
    /// and named by their width.
    static func carriers(_ levels: [Float], start: Double, bin: Double) -> [Carrier] {
        guard levels.count > 2 else { return [] }
        // A single bin that stands out is a spike, not a carrier.
        let smooth = levels.indices.map { i in [levels[max(0, i - 1)], levels[i], levels[min(levels.count - 1, i + 1)]].sorted()[1] }
        var runs: [ClosedRange<Int>] = [], from: Int?
        for i in smooth.indices {
            if smooth[i] > 6 { if from == nil { from = i } } else if let f = from { runs.append(f...(i - 1)); from = nil }
        }
        if let f = from { runs.append(f...(smooth.count - 1)) }
        // Gaps of a bin or two inside a carrier are a dip, not its end.
        runs = runs.reduce(into: []) { all, r in if let l = all.last, r.lowerBound - l.upperBound <= 3 { all[all.count - 1] = l.lowerBound...r.upperBound } else { all.append(r) } }
        return runs.compactMap { r in
            let inside = smooth[r].sorted(), middle = inside[inside.count / 2], edge = max(6, middle - 6)
            guard let a = r.first(where: { smooth[$0] >= edge }), let b = r.last(where: { smooth[$0] >= edge }) else { return nil }
            // Between bins, where the level crosses the edge.
            func cross(_ out: Int, _ inn: Int) -> Double {
                guard smooth.indices.contains(out) else { return Double(inn) }
                let lo = smooth[out], hi = smooth[inn]
                return Double(out) + (hi > lo ? Double((edge - lo) / (hi - lo)) : 0.5) * Double(inn - out)
            }
            let low = start + (cross(a - 1, a) + 0.5) * bin, high = start + (cross(b + 1, b) + 0.5) * bin
            let centre = (low + high) / 2
            guard let band = bands.first(where: { $0.range.contains(centre) }) else { return nil }
            let (kind, channel) = name(width: high - low, band: band.number)
            return Carrier(low: low, high: high, level: middle, kind: kind, channel: channel, band: band.number)
        }
    }

    /// LTE fills nine tenths of its channel and 5G a little more, so a width fits a channel of 1.4, 3, 5, 10, 15 or
    /// 20 MHz or it doesn't. 3G is 3.84 MHz with soft edges, GSM 0.2 MHz, and GSM is left only at 900 MHz.
    static func name(width w: Double, band: Int) -> (Carrier.Kind, Double?) {
        let mhz = w / 1e6
        if band == 8, mhz < 1 { return (.gsm, nil) }
        if mhz >= 1, mhz <= 1.3 { return (.lte, 1.4) }
        for n in [3.0, 5, 10, 15, 20] where mhz >= 0.86 * n && mhz <= 0.975 * n { return (.lte, n) }
        if mhz >= 3.6, mhz < 4.3 { return (.umts, nil) }
        return (.other, nil)
    }
}
