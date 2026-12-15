import SwiftUI

/// Beacons and time signals: where they stand, and which of them get through.
struct BeaconPage: View {
    @Environment(AppModel.self) private var model
    /// Those that guide planes are on the page about aircraft.
    let isForAircraft: Bool
    @AppStorage("beaconMap") private var showsMap = true
    @State private var chosen: String?
    @State private var remote = WorldMap.Remote()

    private var choice: Choice { isForAircraft ? Choice(subject: .aircraft, beacons: true) : Choice(subject: .beacons) }

    var body: some View {
        let all = Beacons.places(model.signals, project: model.project).filter { ($0.kind == .aircraft) == isForAircraft }
        VStack(spacing: 0) {
            if !isForAircraft {
                PageHeader(Subject.beacons.title, "Stations that only say who they are, so that others can tell how far waves get today, and clocks that send the exact time.", about: .beaconProject)
                Divider()
                ReceiverBar(job: .beacons)
            }
            HStack {
                Text(summary(all)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Toggle("Map", isOn: $showsMap).toggleStyle(.button)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .onAppear { if let e = model.arrive(.beacon) { chosen = e.about } }
            Divider()
            if showsMap {
                // Ages grow also when nothing new arrives.
                TimelineView(.periodic(from: .now, by: 20)) { map(all, $0.date) }.frame(maxWidth: .infinity, minHeight: 90, maxHeight: .infinity)
                Divider()
                SignalList(choice: choice).frame(minHeight: 90, maxHeight: 250)
            } else { SignalsView(choice) }
        }
    }

    private func summary(_ all: [Beacon]) -> String {
        let heard = all.count { $0.heard != nil }
        // Named, but nobody knows where they are.
        let lost = !isForAircraft ? [] : model.signals.filter { $0.category == .beacon && $0.mode == .am && $0.station.map { s in !all.contains { $0.id == s } } == true && ($0.hz > 108e6 || $0.hz < 1.8e6) }.compactMap(\.station)
        var t = heard == 0 ? "No beacon with a known place received yet" : "\(heard) \(heard == 1 ? "beacon" : "beacons") received, \(all.count { $0.age() == .now }) in the last 2 hours"
        if !lost.isEmpty { t += ". The place of \(lost.prefix(4).joined(separator: ", "))\(lost.count > 4 ? " and \(lost.count - 4) more" : "") isn’t in the list of aircraft beacons." }
        if model.running, !model.receiver.covers(300_000), !model.isDemo { t += isForAircraft ? ". The RTL-SDR starts at 500 kHz, so it can’t hear the simple beacons below that. The Airspy HF+ can." : ". The RTL-SDR starts at 500 kHz, so it can’t hear the DCF77 and MSF clocks. The Airspy HF+ can." }
        return t
    }

    /// The latest ones lie on top, and their names come first where it is crowded.
    private func map(_ all: [Beacon], _ now: Date) -> some View {
        WorldMap(places: all.sorted { ($0.heard ?? .distantPast, $0.id) < ($1.heard ?? .distantPast, $1.id) }.map { b in
            .init(id: b.id, latitude: b.latitude, longitude: b.longitude, filled: b.heard != nil, rank: b.heard?.timeIntervalSince1970 ?? 0, label: b.heard.map { "\(b.id), \(ago($0))" }, color: Self.color(b.age(at: now)))
        }, lines: [], chosen: $chosen, remote: remote)
            .overlay(alignment: .topLeading) { if let b = all.first(where: { $0.id == chosen }) { card(b).padding(12) } else { legend.padding(12) } }
            .modifier(MapFurniture(remote: remote, all: "Show All Beacons", isEmpty: all.isEmpty))
    }

    /// Orange is new on the map of messages too.
    private static func color(_ age: Beacon.Age?) -> NSColor {
        switch age { case .now: .systemOrange; case .today: .controlAccentColor; case .before, nil: .systemGray }
    }
    private var legend: some View {
        HStack(spacing: 14) {
            ForEach([(Beacon.Age.now, "Last 2 hours"), (.today, "Last 24 hours"), (.before, "Earlier")], id: \.1) { age, text in
                HStack(spacing: 5) { Circle().fill(Color(nsColor: Self.color(age))).frame(width: 8, height: 8); Text(text) }
            }
            HStack(spacing: 5) { Circle().stroke(Color(nsColor: Self.color(nil)), lineWidth: 2).frame(width: 8, height: 8); Text("Not received yet") }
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
