import Foundation

/// How a wave gets here. The frequency decides most of it.
enum Distance: CaseIterable {
    case close, sight, horizon

    /// 30 MHz is a rule of thumb, so a band can be an exception.
    static func of(_ hz: Double) -> Distance {
        switch BandPlan.band(at: hz)?.name {
        case "Wireless gadgets": .close
        case "CB radio": .sight         // nearly always the neighbourhood, though the waves could go farther
        default: hz < 30e6 ? .horizon : .sight
        }
    }
    var title: String { switch self { case .close: "Close by"; case .sight: "In line of sight"; case .horizon: "Over the horizon" } }
    var hint: String { switch self { case .close: "433 MHz"; case .sight: "above 30 MHz"; case .horizon: "below 30 MHz" } }
}

/// What there is to find, whatever technique carries it. Every signal belongs to exactly one.
enum Subject: String, CaseIterable, Identifiable {
    case sensors, localRadio, masts, cb, aircraft, ships, satellites, worldRadio, beacons, people, data, images, unknown
    var id: String { rawValue }

    var title: String {
        switch self {
        case .sensors: "Sensors and remotes"
        case .localRadio: "Local radio"
        case .masts: "Phone masts"
        case .cb: "CB radio"
        case .aircraft: "Aircraft"
        case .ships: "Ships"
        case .satellites: "Satellites"
        case .worldRadio: "World radio"
        case .beacons: "Beacons and clocks"
        case .people: "People talking"
        case .data: "Messages and data"
        case .images: "Pictures"
        case .unknown: "Not identified"
        }
    }
    /// Nil for what comes from near and far.
    var distance: Distance? {
        switch self {
        case .sensors: .close
        case .localRadio, .masts, .cb, .aircraft, .ships, .satellites: .sight
        case .worldRadio, .beacons: .horizon
        case .people, .data, .images, .unknown: nil
        }
    }
    static func all(_ r: Distance?) -> [Subject] { allCases.filter { $0.distance == r } }

    static func of(_ s: Signal) -> Subject { of(s.category, s.hz) }
    static func of(_ b: Band) -> Subject { of(b.category, (b.range.lowerBound + b.range.upperBound) / 2) }
    static func of(_ c: Category, _ hz: Double) -> Subject {
        switch c {
        case .radio: return Distance.of(hz) == .horizon ? .worldRadio : .localRadio
        case .ham: return .people
        case .cb: return .cb
        case .digital: return .data
        case .image: return .images
        case .aircraft: return .aircraft
        case .satellite: return .satellites
        // Those for aircraft belong to them, however far their waves go.
        case .beacon: return ["Navigation beacon band", "Aircraft navigation"].contains(BandPlan.band(at: hz)?.name) ? .aircraft : .beacons
        case .other:
            if BandPlan.landmark(near: hz)?.isNavy == true { return .data }
            guard let band = BandPlan.band(at: hz) else { return .unknown }
            if band.name == "Marine VHF" { return .ships }
            return ChatterPlan.place(band) != nil || band.name.hasPrefix("PMR446") ? .people : .unknown
        }
    }
}

/// What one row of the sidebar switches on and off: jobs of the receiver, and places where it listens for voices. Somebody
/// who doesn't care about aircraft wants neither the planes nor the pilots.
struct Turnable: Equatable {
    var jobs: [Job] = [], places: [ChatterPlan.Place] = []
    var isEmpty: Bool { jobs.isEmpty && places.isEmpty }
    /// A look at everything, which belongs to All signals.
    static let sweep = Turnable(jobs: [.sweep])
}

extension Subject {
    /// Pictures come from satellites and from people, so they have no switch of their own.
    var turnable: Turnable? {
        switch self {
        case .sensors: Turnable(jobs: [.sensors])
        case .localRadio, .worldRadio: Turnable(jobs: [.stations])
        case .masts: Turnable(jobs: [.masts])
        case .cb: Turnable(places: [.cb])
        case .aircraft: Turnable(jobs: [.planes], places: [.airband, .military, .shortwave])
        case .ships: Turnable(jobs: [.ships], places: [.marine])
        case .satellites: Turnable(jobs: [.pictures])
        case .beacons: Turnable(jobs: [.beacons])
        case .people: Turnable(places: [.ham, .services])
        case .data: Turnable(jobs: [.messages])
        case .images, .unknown: nil
        }
    }
    /// Where people talk, by the page they are on.
    static func of(_ p: ChatterPlan.Place) -> Subject { allCases.first { $0.turnable?.places.contains(p) == true } ?? .people }
}

/// Which signals a page shows: those of a subject, or all, and perhaps only the beacons among them or only the rest.
struct Choice: Equatable {
    var subject: Subject?
    var beacons: Bool?
    static let all = Choice()

    func fits(_ s: Signal) -> Bool { (subject == nil || Subject.of(s) == subject) && (beacons == nil || (s.category == .beacon) == beacons) }
    func fits(_ b: Band) -> Bool { (subject == nil || Subject.of(b) == subject) && (beacons == nil || (b.category == .beacon) == beacons) }

    /// The part of a strip of the dial where this page's signals are, with some room either side, so that a page about a few
    /// channels doesn't show them squeezed into one spot. Once there are signals, only the bands they are in count: the page
    /// about aircraft shows the civil airband, until something turns up on the military one. Where that is most of the strip
    /// anyway, all of it.
    func window(in strip: ClosedRange<Double>, signals: [Double] = []) -> ClosedRange<Double> {
        guard subject != nil || beacons != nil else { return strip }
        let here = signals.filter { strip.contains($0) }, bands = BandPlan.bands.filter { fits($0) && strip.contains($0.range.lowerBound) }.map(\.range)
        let used = here.isEmpty ? bands : bands.filter { b in here.contains { b.contains($0) } }
        let all = used.flatMap { [$0.lowerBound, min($0.upperBound, strip.upperBound)] } + here
        guard let low = all.min(), let high = all.max() else { return strip }
        let span = strip.upperBound - strip.lowerBound
        // Never so narrow that the dial shows only a few of its columns.
        let half = max((high - low) * 0.58, 0.015 * span), middle = min(max((low + high) / 2, strip.lowerBound + half), strip.upperBound - half)
        let window = max(strip.lowerBound, middle - half)...min(strip.upperBound, middle + half)
        return window.upperBound - window.lowerBound > 0.6 * span ? strip : window
    }

    /// Round figures in MHz to write under a part of the dial, about six of them.
    static func marks(_ window: ClosedRange<Double>) -> [Double] {
        let low = window.lowerBound / 1e6, high = window.upperBound / 1e6, rough = (high - low) / 6
        let size = pow(10, (log10(rough)).rounded(.down)), step = [1.0, 2, 5, 10].map { $0 * size }.first { $0 >= rough } ?? 10 * size
        let first = (low / step).rounded(.up)
        return stride(from: first, through: (high / step).rounded(.down), by: 1).map { ($0 * step * 1e6).rounded() / 1e6 }
    }
    /// How many figures after the point the marks need.
    static func decimals(_ marks: [Double]) -> Int {
        (0...3).first { d in let f = pow(10, Double(d)); return marks.allSatisfy { abs(($0 * f).rounded() - $0 * f) < 1e-6 } } ?? 3
    }
}
