import Foundation

enum Category: String, Codable, CaseIterable, Identifiable {
    case radio, ham, cb, digital, image, aircraft, satellite, beacon, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .radio: "Radio stations"
        case .ham: "Ham radio"
        case .cb: "CB radio"
        case .digital: "FT8 and digital"
        case .image: "Images"
        case .aircraft: "Aircraft"
        case .satellite: "Satellites"
        case .beacon: "Beacons and time"
        case .other: "Everything else"
        }
    }
    var symbol: String {
        switch self {
        case .radio: "radio"
        case .ham: "person.wave.2"
        case .cb: "truck.box"
        case .digital: "waveform"
        case .image: "photo"
        case .aircraft: "airplane"
        case .satellite: "globe.europe.africa"
        case .beacon: "light.beacon.max"
        case .other: "questionmark.circle"
        }
    }
    /// For the eyes, not for the ears: nothing to record as sound.
    var isData: Bool { self == .digital || self == .image }
    /// Where a signal belongs that an earlier version had put elsewhere.
    static func current(_ s: Signal) -> Category { s.category == .other && s.band == "CB radio" ? .cb : s.category == .digital && s.name.contains("SSTV") ? .image : s.category }
}

struct Band {
    let range: ClosedRange<Double>
    let name: String
    let category: Category
    let mode: Mode
    /// Channel spacing in Hz, counted from `origin`. Zero means signals can sit anywhere.
    var raster = 0.0
    var origin = 0.0
    var isRepeaters: Bool { name.hasSuffix("repeaters") }
}

/// European (ITU Region 1) allocations. This says what is *usually* there, not what was identified.
enum BandPlan {
    static let bands: [Band] = [
        b(0.009, 0.06, "Very long wave", .other, .cw),
        b(0.06, 0.1485, "Below long wave", .other, .cw),
        b(0.1485, 0.2835, "Long wave", .radio, .am, 9_000),
        b(0.2835, 0.472, "Navigation beacon band", .beacon, .am),
        b(0.472, 0.479, "630 m ham band", .ham, .cw),
        b(0.479, 0.5265, "Navigation beacon band", .beacon, .am),
        b(0.5265, 1.6065, "Medium wave", .radio, .am, 9_000),
        b(1.81, 2.0, "160 m ham band", .ham, .lsb),
        b(2.3, 2.495, "120 m broadcast", .radio, .am, 5_000),
        b(2.85, 3.155, "HF aircraft", .aircraft, .usb),
        b(3.2, 3.4, "90 m broadcast", .radio, .am, 5_000),
        b(3.4, 3.5, "HF aircraft", .aircraft, .usb),
        b(3.5, 3.8, "80 m ham band", .ham, .lsb),
        b(3.9, 4.0, "75 m broadcast", .radio, .am, 5_000),
        b(4.65, 4.75, "HF aircraft", .aircraft, .usb),
        b(4.75, 5.06, "60 m broadcast", .radio, .am, 5_000),
        b(5.3515, 5.3665, "60 m ham band", .ham, .usb),
        b(5.48, 5.73, "HF aircraft", .aircraft, .usb),
        b(5.9, 6.2, "49 m broadcast", .radio, .am, 5_000),
        b(6.525, 6.765, "HF aircraft", .aircraft, .usb),
        b(7.0, 7.2, "40 m ham band", .ham, .lsb),
        b(7.2, 7.45, "41 m broadcast", .radio, .am, 5_000),
        b(8.815, 9.04, "HF aircraft", .aircraft, .usb),
        b(9.4, 9.9, "31 m broadcast", .radio, .am, 5_000),
        b(10.005, 10.1, "HF aircraft", .aircraft, .usb),
        b(10.1, 10.15, "30 m ham band", .ham, .cw),
        b(11.175, 11.4, "HF aircraft", .aircraft, .usb),
        b(11.6, 12.1, "25 m broadcast", .radio, .am, 5_000),
        b(13.2, 13.36, "HF aircraft", .aircraft, .usb),
        b(13.57, 13.87, "22 m broadcast", .radio, .am, 5_000),
        b(14.0, 14.35, "20 m ham band", .ham, .usb),
        b(15.1, 15.83, "19 m broadcast", .radio, .am, 5_000),
        b(17.48, 17.9, "16 m broadcast", .radio, .am, 5_000),
        b(17.9, 18.03, "HF aircraft", .aircraft, .usb),
        b(18.068, 18.168, "17 m ham band", .ham, .usb),
        b(18.9, 19.02, "15 m broadcast", .radio, .am, 5_000),
        b(21.0, 21.45, "15 m ham band", .ham, .usb),
        b(21.45, 21.85, "13 m broadcast", .radio, .am, 5_000),
        b(24.89, 24.99, "12 m ham band", .ham, .usb),
        b(25.67, 26.1, "11 m broadcast", .radio, .am, 5_000),
        b(26.96, 27.41, "CB radio", .cb, .nfm, 10_000, 5_000),      // or AM, which the signal shows when it's followed
        b(28.0, 29.2, "10 m ham band", .ham, .usb),
        b(29.2, 29.7, "10 m ham band, FM", .ham, .nfm, 10_000),
        b(50.0, 50.5, "6 m ham band", .ham, .usb),
        b(50.5, 52.0, "6 m ham band, FM", .ham, .nfm, 10_000),
        b(70.0, 70.5, "4 m ham band", .ham, .nfm, 12_500),
        b(87.5, 108.0, "FM radio", .radio, .wfm, 100_000),
        b(108.0, 117.975, "Aircraft navigation", .beacon, .am, 50_000),
        b(117.975, 137.0, "Airband", .aircraft, .am, 25_000 / 3),
        b(137.0, 138.0, "Weather satellites", .satellite, .nfm),
        b(138.0, 144.0, "VHF services", .other, .nfm, 12_500),
        b(144.0, 144.15, "2 m ham band, CW", .ham, .cw),
        b(144.15, 144.4, "2 m ham band, SSB", .ham, .usb),
        b(144.4, 144.49, "2 m beacons", .beacon, .cw),
        b(144.49, 145.59, "2 m ham band, FM", .ham, .nfm, 12_500),
        b(145.59, 145.794, "2 m repeaters", .ham, .nfm, 12_500),
        b(145.794, 146.0, "2 m satellites", .satellite, .nfm, 12_500),
        b(146.0, 156.0, "VHF services", .other, .nfm, 12_500),
        b(156.0, 162.05, "Marine VHF", .other, .nfm, 25_000),
        b(162.05, 174.0, "VHF services", .other, .nfm, 12_500),
        b(174.0, 230.0, "DAB digital radio", .radio, .none),
        b(230.0, 260.0, "Military airband", .aircraft, .am, 25_000),
        b(430.0, 432.0, "70 cm ham band", .ham, .nfm, 12_500),
        b(432.0, 432.5, "70 cm ham band, SSB", .ham, .usb),
        b(432.5, 433.05, "70 cm ham band", .ham, .nfm, 12_500),
        b(433.05, 434.79, "Wireless gadgets", .other, .nfm, 25_000),
        b(434.79, 438.64, "70 cm ham band", .ham, .nfm, 12_500),
        b(438.64, 439.44, "70 cm repeaters", .ham, .nfm, 12_500),
        b(439.44, 440.0, "70 cm ham band", .ham, .nfm, 12_500),
        b(446.0, 446.2, "PMR446 walkie-talkies", .other, .nfm, 12_500, 6_250),
        b(863.0, 870.0, "Wireless gadgets", .other, .nfm),
    ]

    private static func b(_ lo: Double, _ hi: Double, _ name: String, _ c: Category, _ m: Mode,
                          _ raster: Double = 0, _ origin: Double = 0) -> Band {
        Band(range: (lo * 1e6)...(hi * 1e6), name: name, category: c, mode: m, raster: raster, origin: origin)
    }

    /// Parts of the ham bands kept for Morse in Region 1.
    static let morse: [ClosedRange<Double>] = [1.81...1.838, 3.5...3.57, 7.0...7.04, 10.1...10.13, 14.0...14.07, 18.068...18.095,
                                               21.0...21.07, 24.89...24.915, 28.0...28.07].map { ($0.lowerBound * 1e6)...($0.upperBound * 1e6) }

    static func band(at hz: Double) -> Band? { bands.first { $0.range.contains(hz) } }
    /// What is most likely to be heard at a frequency that somebody tunes to by hand.
    static func usualMode(at hz: Double) -> Mode {
        landmark(near: hz)?.mode ?? (morse.contains { $0.contains(hz) } ? .cw : band(at: hz)?.mode ?? .am)
    }

    struct Landmark {
        let hz: Double; let name: String; let category: Category; let mode: Mode; var width = 400.0
        /// Down here power supplies make noise everywhere, so a name counts only after the signal has proved it.
        var needsProof: Bool { hz < 100_000 || teletype != nil }
        /// Read letter by letter, for as long as it takes.
        var teletype: (kind: Teletype.Kind, shift: Double)? {
            name.hasPrefix("NAVTEX") ? (.navtex, 170) : name.hasPrefix("Teletype") ? (.weather, hz < 200_000 ? 85 : 450) : nil
        }
        var isNavy: Bool { name.hasPrefix("Submarine") }
        var isProject: Bool { name == "International beacon project" }
        var isClock: Bool { name.contains("time signal") }
        /// Drawn line by line.
        var isMap: Bool { name.hasPrefix("Weather maps") }
        /// Texts that the app can read, so it needs to keep no sound.
        var isText: Bool { teletype != nil || ["FT8", "FT4", "JS8", "WSPR", "PSK31", "RTTY", "Olivia", "APRS", "ACARS", "packet"].contains { name.contains($0) } }
        /// Where people type to each other.
        var isTyping: Bool { ["PSK31", "RTTY", "Olivia"].contains(name) }
        /// Machines talking to machines.
        var isData: Bool { category.isData || ["ACARS", "AIS", "VDL2"].contains { name.contains($0) } }
    }

    private static func digital(_ name: String, _ mode: Mode, as category: Category = .digital, _ mhz: Double...) -> [Landmark] {
        mhz.map { Landmark(hz: $0 * 1e6, name: name, category: category, mode: mode, width: 3_000) }
    }

    /// The number of a CB channel. They mostly go up in steps of 10 kHz, but five places between them belong to toys and remote controls,
    /// and 23 was there before 24 and 25 were squeezed in below it.
    static func channelCB(_ hz: Double) -> Int? {
        let k = Int((hz / 1e4).rounded(.down)) - 2_696       // 26.965 MHz is 0
        guard (0...44).contains(k), abs(hz - (26.965e6 + Double(k) * 1e4)) < 2_500 else { return nil }
        switch k {
        case 3, 8, 13, 18, 23: return nil
        case 27: return 24
        case 28: return 25
        case 29: return 23
        case 30...: return k - 4
        default: return k + 1 - [3, 8, 13, 18, 23].count { $0 < k }
        }
    }

    /// Frequencies with one well-known use.
    static let landmarks: [Landmark] =
        // Navies talk to submarines down here, because only very long waves reach into the sea.
        [(16.4, "Norway, JXN"), (18.1, "Russia, RDL"), (18.3, "France, HWU"), (19.58, "England, GQD"), (20.27, "Italy, ICV"), (20.9, "France, FTA"), (21.75, "France, HWU"),
         (22.1, "England, GVT"), (23.4, "Germany, DHO38"), (24.0, "USA, NAA"), (26.7, "Turkey, TBB")].map {
            Landmark(hz: $0.0 * 1e3, name: "Submarine radio, \($0.1)", category: .other, mode: .cw, width: 120)
        } +
        digital("WSPR", .usb, 1.8366, 3.5686, 5.2872, 5.3647, 7.0386, 10.1387, 14.0956, 18.1046, 21.0946, 24.9246, 28.1246, 50.293, 144.489)
        // Calls are made around 1.4 kHz higher, beside FT8 or PSK31, so these come first. On 30 m that is within the piece of PSK31,
        // and on 160 m where Morse from far away is.
        + digital("Olivia", .usb, 3.5715, 7.0715, 14.0715, 21.0715, 28.1215)
        + digital("FT8", .usb, 1.840, 3.573, 5.357, 7.074, 10.136, 14.074, 18.100, 21.074, 24.915, 28.074, 144.174)
        + digital("FT4", .usb, 10.140, 14.080, 18.104, 21.140, 24.919, 28.180)
        // JS8Call's own; on 17 m and 60 m it shares FT4's and FT8's.
        + digital("JS8", .usb, 1.842, 3.578, 7.078, 10.130, 14.078, 21.078, 24.922, 28.078, 50.318, 144.178)
        + digital("PSK31", .usb, 3.580, 7.040, 10.142, 14.070, 21.070, 28.120)
        + digital("RTTY", .usb, 3.583, 3.5857, 7.043, 10.1445, 14.083, 14.0857, 14.0884, 18.107, 21.083, 21.0857, 21.0884, 28.083, 28.0857)
        // Here FT8 and JS8 use the same frequencies, and much more often.
        + digital("Olivia", .usb, 18.1015, 24.9215)
        + [490_000, 518_000].map { Landmark(hz: $0, name: "NAVTEX, safety messages for ships", category: .digital, mode: .cw, width: 300) }
        + [147_300, 4_583_000, 7_646_000, 10_100_800, 11_039_000, 14_467_300].map { Landmark(hz: $0, name: "Teletype, German weather service", category: .digital, mode: .cw, width: 300) }
        // White is 425 Hz above the published frequency and black 425 Hz below, which a radio for voices turns into a tone if it's tuned 1.9 kHz lower.
        + digital("Weather maps, German weather service", .usb, as: .image, 3.8531, 7.8781, 13.8806)
        + digital("Pictures (SSTV)", .lsb, as: .image, 3.735, 7.165) + digital("Pictures (SSTV)", .usb, as: .image, 14.230, 21.340, 28.680) + [
            .init(hz: 60_000, name: "MSF time signal, England", category: .beacon, mode: .cw, width: 150),
            .init(hz: 77_500, name: "DCF77 time signal, Frankfurt", category: .beacon, mode: .cw, width: 200),
            .init(hz: 17_200, name: "SAQ Grimeton, Sweden", category: .beacon, mode: .cw, width: 100),
            .init(hz: 4_996_000, name: "RWM time signal, Moscow", category: .beacon, mode: .cw),
            .init(hz: 5_000_000, name: "Standard time and frequency", category: .beacon, mode: .am),
            .init(hz: 9_996_000, name: "RWM time signal, Moscow", category: .beacon, mode: .cw),
            .init(hz: 10_000_000, name: "Standard time and frequency", category: .beacon, mode: .am),
            .init(hz: 14_996_000, name: "RWM time signal, Moscow", category: .beacon, mode: .cw),
            .init(hz: 15_000_000, name: "Standard time and frequency", category: .beacon, mode: .am),
            .init(hz: 14_100_000, name: "International beacon project", category: .beacon, mode: .cw),
            .init(hz: 18_110_000, name: "International beacon project", category: .beacon, mode: .cw),
            .init(hz: 21_150_000, name: "International beacon project", category: .beacon, mode: .cw),
            .init(hz: 24_930_000, name: "International beacon project", category: .beacon, mode: .cw),
            .init(hz: 28_200_000, name: "International beacon project", category: .beacon, mode: .cw),
            .init(hz: 121_500_000, name: "Aircraft emergency", category: .aircraft, mode: .am, width: 3_000),
            .init(hz: 131_525_000, name: "Aircraft text messages (ACARS)", category: .aircraft, mode: .am, width: 3_000),
            .init(hz: 131_550_000, name: "Aircraft text messages (ACARS)", category: .aircraft, mode: .am, width: 3_000),
            .init(hz: 131_825_000, name: "Aircraft text messages (ACARS)", category: .aircraft, mode: .am, width: 3_000),
            .init(hz: 131_725_000, name: "Aircraft text messages (ACARS)", category: .aircraft, mode: .am, width: 3_000),
            .init(hz: 136_975_000, name: "Aircraft data link (VDL2)", category: .aircraft, mode: .am, width: 6_000),
            .init(hz: 144_390_000, name: "APRS position reports in North America", category: .digital, mode: .nfm, width: 3_000),
            .init(hz: 144_800_000, name: "APRS position reports", category: .digital, mode: .nfm, width: 3_000),
            .init(hz: 145_500_000, name: "2 m FM calling", category: .ham, mode: .nfm, width: 3_000),
            .init(hz: 137_100_000, name: "Meteor weather satellite", category: .satellite, mode: .lrpt, width: 65_000),
            .init(hz: 137_900_000, name: "Meteor weather satellite", category: .satellite, mode: .lrpt, width: 65_000),
            .init(hz: 145_800_000, name: "Space station downlink", category: .satellite, mode: .nfm, width: 4_000),
            .init(hz: 145_825_000, name: "Space station packet radio", category: .satellite, mode: .nfm, width: 4_000),
            .init(hz: 156_800_000, name: "Marine channel 16", category: .other, mode: .nfm, width: 3_000),
            .init(hz: 161_975_000, name: "Ship positions (AIS)", category: .other, mode: .nfm, width: 3_000),
            .init(hz: 162_025_000, name: "Ship positions (AIS)", category: .other, mode: .nfm, width: 3_000),
        ]

    /// Where the Russian weather satellites send their pictures.
    static let weatherSatellites = landmarks.filter { $0.mode == .lrpt }.map(\.hz)

    static func landmark(near hz: Double) -> Landmark? {
        // Some share their piece of a band. Then the exact frequency decides.
        landmarks.first { $0.mode == .usb && abs(hz - $0.hz) < 1 } ?? landmarks.first {
            switch $0.mode {
            // All of WSPR happens in 200 Hz.
            case .usb where $0.name == "WSPR": abs(hz - $0.hz) <= 60 || abs(hz - $0.hz - 1_500) <= 200
            // Beside the calls there may be voices, or FT8.
            case .usb where $0.name == "Olivia": abs(hz - $0.hz - 1_400) <= 400
            case .usb: hz >= $0.hz - 100 && hz <= $0.hz + $0.width
            case .lsb: hz <= $0.hz + 100 && hz >= $0.hz - $0.width
            default: abs(hz - $0.hz) <= $0.width
            }
        }
    }

    /// DAB blocks are 1.5 MHz wide: visible in the sweep, but too wide for this receiver to decode.
    static let dabBlocks: [(name: String, hz: Double)] = {
        var out: [(String, Double)] = []
        for (row, first) in [(5, 174.928), (6, 181.936), (7, 188.928), (8, 195.936), (9, 202.928), (10, 209.936), (11, 216.928), (12, 223.936)] {
            for (i, letter) in ["A", "B", "C", "D"].enumerated() {
                out.append(("\(row)\(letter)", (first + Double(i) * 1.712) * 1e6))
            }
        }
        return out
    }()
}

func megahertz(_ hz: Double) -> String {
    func short(_ format: String, _ v: Double, _ unit: String, keep: Int) -> String {
        var t = String(format: format, v)
        while t.hasSuffix("0"), t.split(separator: ".").last!.count > keep { t.removeLast() }
        return (t.hasSuffix(".") ? String(t.dropLast()) : t) + " " + unit
    }
    if hz < 1e6 { return short("%.2f", hz / 1e3, "kHz", keep: 0) }
    return hz > 87e6 && hz < 108.01e6 ? short("%.1f", hz / 1e6, "MHz", keep: 1) : short("%.4f", hz / 1e6, "MHz", keep: 3)
}
