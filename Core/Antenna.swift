import Foundation

/// How to set up the telescopic antenna of the RTL-SDR's kit for what one wants to hear: which way to turn it and how far to
/// pull out each arm. Each arm a little shorter than a quarter of the wavelength, about 7,100 / MHz centimetres, as the
/// table on rabbitsdr.com/antenna gives it. It's advice, not a measurement.
struct AntennaAdvice: Equatable {
    enum Stance: Equatable { case upright, flat, wire }
    var stance: Stance
    /// The first line, such as "Upright, each arm 6.5 cm".
    var title: String
    /// Why, and what else is worth knowing.
    var why: String
    /// What the folded box says, such as "upright, 6.5 cm".
    var short: String
}

enum Antenna {
    /// One thing to hear and the length of each arm for it, in centimetres. Nil for what wants a long wire instead.
    struct Use: Equatable {
        let name: String, cm: Double?
        init(_ name: String, _ cm: Double?) { self.name = name; self.cm = cm }
    }

    /// Below 30 MHz a wire of 5 to 10 metres hears far more than any telescopic arm.
    static let wire = AntennaAdvice(stance: .wire, title: "A wire of 5 to 10 metres",
                                    why: "Below 30 MHz the arms are far too short. A wire out of a window or along a fence hears much more.", short: "a wire, 5 to 10 m")

    /// For one row of the sidebar. Nil for what has no single use, which gets `compromise`.
    static func advice(for s: Subject) -> AntennaAdvice? {
        switch s {
        case .sensors: upright(16.5, "For 433 MHz; sensors at 868 MHz want 8 cm. They send from small upright antennas, a few metres to a few hundred away.")
        case .localRadio: upright(71, "For FM; DAB wants 34 cm. DAB towers send upright waves. If an FM station is weak, try the antenna lying level too: some towers send that way.")
        case .masts: upright(8, "A middle for 700 to 1500 MHz. Masts send slanted both ways, and upright catches some of each.")
        case .cb: AntennaAdvice(stance: .upright, title: "Upright, arms all the way out", why: "A quarter of the wave at 27 MHz is 2.6 m, longer than the arms. A wire of 5 to 10 metres does better.", short: "upright, all out")
        case .aircraft: upright(6.5, "Planes send at 1090 MHz from antennas under their belly, upright like yours. For pilots’ voices: 57 cm. Higher up, at a window, it hears farther.")
        case .ships: upright(45, "Ships send at 162 MHz from upright antennas on their masts. Higher up, with a view of the water, it hears farther.")
        case .satellites: flat("Turned so that it lies north and south. Satellites pass overhead, where an upright antenna hears least.")
        case .worldRadio: wire
        case .beacons: AntennaAdvice(stance: .wire, title: wire.title, why: "Time signals and the beacons of radio amateurs are below 30 MHz, where only a long wire does well.", short: wire.short)
        case .people: upright(49, "For radio amateurs at 145 MHz. Walkie-talkies at 446 MHz want 16 cm, voices on short wave a wire.")
        case .data: AntennaAdvice(stance: .wire, title: wire.title, why: "FT8, JS8, WSPR and teletype are on short wave, where a long wire does best. For packet radio at 145 MHz: upright, 49 cm.", short: wire.short)
        case .images: flat("For weather satellites, turned north and south. Weather maps come by short-wave fax and want a wire.")
        case .unknown: nil
        }
    }

    /// What each row that is switched on wants. Aircraft are two: the planes' positions and the pilots' voices.
    static func uses(_ s: Subject) -> [Use] {
        switch s {
        case .sensors: [Use("sensors", 16.5)]
        case .localRadio: [Use("FM stations", 71)]
        case .masts: [Use("phone masts", 8)]
        case .cb: [Use("CB radios", nil)]
        case .aircraft: [Use("planes", 6.5), Use("pilots", 57)]
        case .ships: [Use("ships", 45)]
        case .satellites: [Use("satellites", 53)]
        case .worldRadio: [Use("world radio stations", nil)]
        case .beacons: [Use("beacons", nil)]
        case .people: [Use("radio amateurs", 49)]
        case .data: [Use("messages", nil)]
        case .images, .unknown: []
        }
    }

    /// One length for everything switched on: the one that suits the most of it, within a fifth either way. What it
    /// doesn't suit is named, so that whoever cares most about that can set it for that.
    static func compromise(for subjects: [Subject]) -> AntennaAdvice {
        let uses = subjects.flatMap(uses), arms = uses.filter { $0.cm != nil }, wires = uses.filter { $0.cm == nil }
        guard !uses.isEmpty else {
            return upright(50, "Nothing is switched on. Around 50 cm an arm is a good middle for pilots, ships and radio amateurs.")
        }
        guard !arms.isEmpty else {
            return AntennaAdvice(stance: .wire, title: wire.title, why: "All that is switched on is below 30 MHz, where the arms are far too short. A wire out of a window or along a fence hears much more.", short: wire.short)
        }
        func fits(_ u: Use, _ cm: Double) -> Bool { abs(u.cm! - cm) <= cm / 5 }
        // The largest group; of groups as large, the one that comes first.
        var best: [Use] = []
        for a in arms { let group = arms.filter { fits($0, a.cm!) }; if group.count > best.count { best = group } }
        let lengths = best.map { $0.cm! }.sorted(), middle = lengths.count / 2
        let cm = lengths.count % 2 == 1 ? lengths[middle] : ((lengths[middle - 1] + lengths[middle]) / 2).rounded()
        let left = arms.filter { u in !best.contains(u) }

        var why: [String] = []
        if left.isEmpty, wires.isEmpty { why.append(arms.count == 1 ? "Right for \(arms[0].name)." : "Right for all that is switched on: \(list(best.map(\.name))).") }
        else { why.append((best.count == 1 ? "Set for " : "Fair for ") + list(best.map(\.name)) + ".") }
        if !left.isEmpty { why.append(sentence(left.enumerated().map { $0.offset == 0 ? "\($0.element.name) want \(length($0.element.cm!))" : "\($0.element.name) \(length($0.element.cm!))" })) }
        if !wires.isEmpty { why.append(wires.count == 1 ? sentence(["\(wires[0].name) want a wire"]) : "All that is below 30 MHz wants a wire.") }
        if subjects.contains(.satellites) { why.append("For a satellite pass, lay it flat.") }
        let title = "Upright, each arm \(length(cm))" + (best.count > 1 && !(left.isEmpty && wires.isEmpty) ? ": a middle" : "")
        return AntennaAdvice(stance: .upright, title: title, why: why.joined(separator: " "), short: "upright, \(length(cm))")
    }

    static func length(_ cm: Double) -> String { cm >= 100 ? String(format: "%g m", (cm / 10).rounded() / 10) : String(format: "%g cm", cm) }

    private static func upright(_ cm: Double, _ why: String) -> AntennaAdvice {
        AntennaAdvice(stance: .upright, title: "Upright, each arm \(length(cm))", why: why, short: "upright, \(length(cm))")
    }
    private static func flat(_ why: String) -> AntennaAdvice {
        AntennaAdvice(stance: .flat, title: "Flat in a V of 120°, each arm 53 cm", why: why, short: "flat V, 53 cm")
    }
    private static func list(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
    /// "planes want 6.5 cm, sensors 16.5 cm" as a sentence of its own.
    private static func sentence(_ parts: [String]) -> String {
        let s = list(parts) + "."
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}
