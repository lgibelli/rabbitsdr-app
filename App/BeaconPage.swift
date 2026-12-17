import SwiftUI

/// Beacons and time signals: where they stand, and which of them get through. Above the list there is the map of all of them,
/// or, for the one picked in the list, what it says beside where it is.
struct BeaconPage: View {
    @Environment(AppModel.self) private var model
    /// Those that guide planes are on the page about aircraft.
    let isForAircraft: Bool
    @State private var chosen: String?
    @State private var remote = WorldMap.Remote()
    /// Picked, but put away to see all of them again.
    @State private var hidden: String?

    private var choice: Choice { isForAircraft ? Choice(subject: .aircraft, beacons: true) : Choice(subject: .beacons) }

    var body: some View {
        let all = Beacons.places(model.signals, project: model.project).filter { ($0.kind == .aircraft) == isForAircraft }
        let listed = model.listed(choice), lines = lines(listed, all)
        let staged = model.picked.flatMap { p in p.id == hidden ? nil : listed.first { $0.id == p.id } }
            .flatMap { s in DecodedView.suits(s, model) || beacon(of: s, all) != nil || lines[s.id] != nil ? s : nil }
        VStack(spacing: 0) {
            if !isForAircraft {
                PageHeader(Subject.beacons.title, "Stations that only say who they are, so that others can tell how far waves get today, and clocks that send the exact time.", about: .beaconProject)
                Divider()
                ReceiverBar(job: .beacons)
            }
            Text(summary(all, listed, lines)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            if let s = staged {
                StageBar(signal: s, title: DecodedView.suits(s, model) ? "What it says" : "Where it is", back: "Show All Beacons") { hidden = s.id }
                Divider()
            }
            // Ages grow also when nothing new arrives.
            TimelineView(.periodic(from: .now, by: 20)) { t in stage(all, lines, staged, t.date) }.frame(maxWidth: .infinity, minHeight: 90, maxHeight: .infinity)
            Divider()
            SignalList(choice: choice).frame(minHeight: 90, maxHeight: 250)
        }
        .onAppear { if let e = model.arrive(.beacon) { chosen = e.about } }
        .stages(staged?.id)
        .onChange(of: model.picked?.id) { hidden = nil }
    }

    private func summary(_ all: [Beacon], _ listed: [Signal], _ lines: [String: BeaconLine]) -> String {
        let heard = all.count { $0.heard != nil }
        var said = [heard == 0 ? "No beacon with a known place received yet" : "\(heard) \(heard == 1 ? "beacon" : "beacons") received, \(all.count { $0.age() == .now }) in the last 2 hours"]
        // Named, but nobody knows where they are.
        let lost = !isForAircraft ? [] : listed.filter { $0.category == .beacon && $0.mode == .am && ($0.hz > 108e6 || $0.hz < 1.8e6) && $0.station.map { s in !all.contains { $0.id == s } } == true }
        if !lost.isEmpty {
            let names = lost.prefix(4).compactMap(\.station).joined(separator: ", ") + (lost.count > 4 ? " and \(lost.count - 4) more" : "")
            said.append("\(names) \(lost.count == 1 ? "isn’t" : "aren’t") in OurAirports’ list of aircraft beacons, so nobody knows where \(lost.count == 1 ? "it stands" : "they stand")"
                        + (lost.contains { lines[$0.id] != nil } ? ". The map shows the direction from you instead, from what \(lost.count == 1 ? "it says" : "they say")" : ""))
        }
        if model.running, !model.receiver.covers(300_000), !model.isDemo {
            said.append(isForAircraft ? "The RTL-SDR starts at 500 kHz, so it can’t hear the simple beacons below that. The Airspy HF+ can" : "The RTL-SDR starts at 500 kHz, so it can’t hear the DCF77 and MSF clocks. The Airspy HF+ can")
        }
        return said.joined(separator: ". ") + "."
    }

    /// The line each VOR says you are on, for those whose direction was measured.
    private func lines(_ listed: [Signal], _ all: [Beacon]) -> [String: BeaconLine] {
        var out: [String: BeaconLine] = [:]
        for s in listed {
            guard case .bearing(let radial, _, _) = model.guidance(s) else { continue }
            let b = beacon(of: s, all)
            out[s.id] = BeaconLine.of(s.station ?? megahertz(s.hz), radial: radial, beacon: b.map { Globe(latitude: $0.latitude, longitude: $0.longitude) }, you: model.place)
        }
        return out
    }
    /// The beacon on the map that a signal in the list is.
    private func beacon(of s: Signal, _ all: [Beacon]) -> Beacon? {
        all.filter { b in b.hz.map { abs($0 - s.hz) < 500 } == true && (b.kind != .aircraft || b.id == s.station) }.max { ($0.heard ?? .distantPast) < ($1.heard ?? .distantPast) }
    }

    // MARK: Above the list

    @ViewBuilder private func stage(_ all: [Beacon], _ lines: [String: BeaconLine], _ s: Signal?, _ now: Date) -> some View {
        if let s {
            let b = beacon(of: s, all), line = lines[s.id], drawing = DecodedView.suits(s, model), mapped = b != nil || line != nil
            GeometryReader { geo in
                let both = drawing && mapped && geo.size.width >= 720
                HStack(spacing: 0) {
                    if drawing {
                        ScrollView {
                            DecodedView(signal: s).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(width: both ? 400 : geo.size.width)
                    }
                    if both { Divider() }
                    if !drawing || both { focus(s, b, line, now) }
                }
            }
        } else { map(all, lines, now) }
    }

    /// One beacon, where you are, and the line between.
    private func focus(_ s: Signal, _ b: Beacon?, _ line: BeaconLine?, _ now: Date) -> some View {
        let you = model.place
        var places: [WorldMap.Place] = []
        if let b { places.append(.init(id: b.id, latitude: b.latitude, longitude: b.longitude, filled: b.heard != nil, label: b.heard.map { "\(b.id), \(ago($0))" }, color: Self.color(b.age(at: now)))) }
        if let you, line != nil || b?.kind == .aircraft { places.append(Self.you(you)) }
        let area = places.map { ($0.latitude, $0.longitude) } + (line?.points.map { ($0.latitude, $0.longitude) } ?? [])
        return WorldMap(places: places, lines: [], rays: line.map { [ray($0)] } ?? [], chosen: .constant(nil), remote: remote, closest: 2_000, area: area)
            .id(s.id)       // another beacon begins with the map fitted to it
            .overlay(alignment: .topLeading) { if let line, case .bearing(let radial, _, _) = model.guidance(s) { caption(line, radial).padding(12) } }
            .modifier(MapFurniture(remote: remote, all: "Show All of It", isEmpty: false))
    }

    /// What the line means, in words.
    private func caption(_ l: BeaconLine, _ radial: Double) -> some View {
        let turned = "Magnetic north is \(String(format: "%.1f", abs(l.declination)))° \(l.declination < 0 ? "west" : "east") of true north \(l.isAnchored ? "there" : "here")"
        let said = "\(l.name) says you are \(Int(radial.rounded()) % 360)° from magnetic north as seen from it"
        let text = l.isAnchored
            ? "\(said). \(turned), so on the map that is \(Int(l.heading.rounded()) % 360)°. You are somewhere on this line, where the line of another beacon would cross it."
            : "\(said). Nobody knows where \(l.name) stands. \(turned), so it lies towards \(Int(l.heading.rounded()) % 360)° from you, somewhere along this line. On the ground, hills and the curve of the Earth hide a beacon after some tens of kilometres, so the line fades out at \(Int(BeaconLine.reach)) km."
        return Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            .padding(10).frame(maxWidth: 340, alignment: .leading).background(.regularMaterial, in: .rect(cornerRadius: 8))
    }

    private func ray(_ l: BeaconLine) -> WorldMap.Ray {
        .init(points: l.points, fades: !l.isAnchored, label: l.isAnchored ? nil : "\(l.name) is somewhere along here", color: NSColor(Category.beacon.color))
    }
    private static func you(_ g: Globe) -> WorldMap.Place { .init(id: "You", latitude: g.latitude, longitude: g.longitude, rank: .infinity, color: .systemRed) }

    /// All of them. The latest ones lie on top, and their names come first where it is crowded.
    private func map(_ all: [Beacon], _ lines: [String: BeaconLine], _ now: Date) -> some View {
        var places: [WorldMap.Place] = all.sorted { ($0.heard ?? .distantPast, $0.id) < ($1.heard ?? .distantPast, $1.id) }.map { b in
            .init(id: b.id, latitude: b.latitude, longitude: b.longitude, filled: b.heard != nil, rank: b.heard?.timeIntervalSince1970 ?? 0, label: b.heard.map { "\(b.id), \(ago($0))" }, color: Self.color(b.age(at: now)))
        }
        if let you = model.place, !lines.isEmpty || isForAircraft { places.append(Self.you(you)) }
        let rays = lines.values.sorted { $0.name < $1.name }.map(ray)
        // Aircraft beacons are all near; the others are all over the world.
        let area = isForAircraft ? places.map { ($0.latitude, $0.longitude) } + rays.flatMap { $0.points.map { ($0.latitude, $0.longitude) } } : nil
        return WorldMap(places: places, lines: [], rays: rays, chosen: $chosen, remote: remote, closest: isForAircraft ? 400 : 24, area: area)
            .overlay(alignment: .topLeading) { if let b = all.first(where: { $0.id == chosen }) { card(b).padding(12) } else { legend(lines: !lines.isEmpty).padding(12) } }
            .modifier(MapFurniture(remote: remote, all: "Show All Beacons", isEmpty: places.isEmpty))
    }

    /// Orange is new on the map of messages too.
    private static func color(_ age: Beacon.Age?) -> NSColor {
        switch age { case .now: .systemOrange; case .today: .controlAccentColor; case .before, nil: .systemGray }
    }
    private func legend(lines: Bool) -> some View {
        HStack(spacing: 14) {
            ForEach([(Beacon.Age.now, "Last 2 hours"), (.today, "Last 24 hours"), (.before, "Earlier")], id: \.1) { age, text in
                HStack(spacing: 5) { Circle().fill(Color(nsColor: Self.color(age))).frame(width: 8, height: 8); Text(text) }
            }
            HStack(spacing: 5) { Circle().stroke(Color(nsColor: Self.color(nil)), lineWidth: 2).frame(width: 8, height: 8); Text("Not received yet") }
            if lines { HStack(spacing: 5) { Capsule().fill(Category.beacon.color).frame(width: 16, height: 3); Text("Where a beacon says you are") } }
        }
        .font(.caption).padding(.horizontal, 8).padding(.vertical, 5).background(.background.opacity(0.85), in: .rect(cornerRadius: 6))
    }

    /// The four dashes of an international beacon, and which of them got through.
    private func dashes(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(["100 W", "10 W", "1 W", "0.1 W"].enumerated()), id: \.offset) { k, watts in
                    VStack(spacing: 2) {
                        Capsule().fill(k < n ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.quaternary)).frame(width: 44, height: 6)
                        Text(watts).font(.caption).foregroundStyle(k < n ? .primary : .secondary)
                    }
                }
            }
            Text(n == 0 ? "The call got through, but none of the dashes." : n == 4 ? "All four got through, so a tenth of a watt is enough." : "\(["One", "Two", "Three"][n - 1]) of four got through, so it takes about \(["100 watts", "10 watts", "1 watt"][n - 1]).")
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    /// The same two as in the list below.
    @ViewBuilder private func buttons(_ b: Beacon) -> some View {
        let hz = b.place(covered: model.receiver.covers), signal = hz.flatMap { model.signals.nearest(to: $0, b.mode) }
        HStack(spacing: 8) {
            if let s = signal, s.loop != nil {
                let plays = model.playing == .loop && model.current?.id == s.id
                Button(plays ? "Stop" : "Play Recording", systemImage: plays ? "stop.fill" : "play.fill") { model.open(s) }
            }
            if let hz {
                if model.playing == .live, let c = model.current, c.mode == b.mode, abs(c.hz - hz) < 300 { Button("Stop", systemImage: "stop.fill") { model.stopPlaying() } }
                else { Button("Tune In", systemImage: "antenna.radiowaves.left.and.right") { if let signal { model.listen(signal) } else { model.listen(hz: hz, mode: b.mode) } }.disabled(!model.running).help(b.kind == .time ? "Listen live and watch how the signal is read" : "Go to this frequency and listen live") }
            }
        }
        .padding(.vertical, 4)
    }

    private func card(_ b: Beacon) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(b.id).font(.headline).textSelection(.enabled); InfoButton(about: .of(b)); Spacer(minLength: 12); Button("Close", systemImage: "xmark") { chosen = nil }.labelStyle(.iconOnly).buttonStyle(.borderless) }
            Text("\(b.kind.rawValue), \(b.place)")
            if let d = b.heard { Since(date: d) { Text("Received \(ago(d))" + (b.hz.map { " on \(megahertz($0))" } ?? "") + (b.snr.map { ", \(Int($0)) dB" } ?? "")) } } else { Text("Not received yet") }
            Text(b.message)
            if let n = b.dashes { dashes(n) }
            buttons(b)
            if !model.isDemo { LinkRow(links: b.links) }
            if b.kind == .project { Text("Eighteen beacons share five frequencies and take turns, ten seconds each. The app listens for them every 40 minutes.").foregroundStyle(.secondary) }
        }
        .font(.callout).padding(12).frame(maxWidth: 300, alignment: .leading).background(.regularMaterial, in: .rect(cornerRadius: 8))
    }
}
