import SwiftUI

/// Planes or ships around here, on a map and as a list.
struct CraftsView: View {
    @Environment(AppModel.self) private var model
    let kind: Craft.Traffic
    @State private var chosen: String?
    @State private var remote = WorldMap.Remote()
    @State private var order = [KeyPathComparator(\Craft.title)]

    private var crafts: [Craft] { model.crafts(kind) }
    /// Planes not heard for five minutes. They stay listed for an hour, greyed and last, and leave the map unless chosen.
    private func isQuiet(_ c: Craft) -> Bool { AppModel.isQuiet(c) }
    private func ink(_ c: Craft) -> HierarchicalShapeStyle { isQuiet(c) ? .secondary : .primary }
    /// Between turns of the receiver, the others have flown on.
    private func isFresh(_ c: Craft) -> Bool { Date().timeIntervalSince(c.lastSeen) < (kind == .planes ? 90 : 600) }

    var body: some View {
        VStack(spacing: 0) {
            ReceiverBar(job: kind == .planes ? .planes : .ships)
            if crafts.isEmpty { empty.frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                VSplitView {
                    // What was heard some minutes ago fades also when nothing new arrives.
                    TimelineView(.periodic(from: .now, by: 15)) { _ in map }.frame(maxWidth: .infinity, minHeight: 140, idealHeight: 420, maxHeight: .infinity)
                    TimelineView(.periodic(from: .now, by: 15)) { _ in table }.frame(maxWidth: .infinity, minHeight: 110, idealHeight: 240, maxHeight: .infinity)
                }
            }
        }
        .onAppear { if let e = model.arrive(kind == .planes ? .plane : .ship) { chosen = e.about } }
        .onChange(of: crafts.contains { $0.id == chosen }) { _, there in if !there { chosen = nil } }
    }

    @ViewBuilder private var empty: some View {
        let job: Job = kind == .planes ? .planes : .ships
        if !model.canHear(job) {
            ContentUnavailableView("Planes need an RTL-SDR", systemImage: "airplane", description: Text("They send at 1090 MHz, and the Airspy HF+ stops at 260 MHz. With an RTL-SDR, also one beside the Airspy, you see them here on a map. What pilots say, the text messages and the beacons come in with either."))
        } else {
            let last = model.lastHeard(kind), noun = kind == .planes ? "plane" : "ship"
            ContentUnavailableView(last != nil ? "No \(noun) at the moment" : model.focus == job ? "Waiting for the first \(noun)" : "Nothing heard yet", systemImage: kind == .planes ? "airplane" : "ferry",
                                   description: Text((last.map { "The last one, \($0.title), was heard at \(clock($0.lastSeen)). The diary under Now keeps them all.\n\n" } ?? "") + (kind == .planes
                                       ? "Every aircraft with the usual equipment sends several times a second. Their waves travel in straight lines, so an antenna at a window sees only part of the sky."
                                       : "Moving ships send every few seconds, those at anchor every three minutes. Far from the sea and from large rivers there is nothing to hear.")))
        }
    }

    private var map: some View {
        let placed = crafts.filter { $0.latitude != nil && (!isQuiet($0) || $0.id == chosen) }
        return WorldMap(places: placed.map { .init(id: $0.id, latitude: $0.latitude!, longitude: $0.longitude!, filled: $0.kind != .mark && isFresh($0), rank: $0.height ?? $0.speed ?? 0, label: $0.title, heading: $0.kind == .mark ? nil : $0.course) },
                        lines: [], trails: placed.filter { c in c.id == chosen || !placed.contains { $0.id == chosen } }.map { $0.track.map { ($0.latitude, $0.longitude) } }, chosen: $chosen, remote: remote, closest: 110)
            .overlay(alignment: .topLeading) { if let c = crafts.first(where: { $0.id == chosen }) { card(c).padding(12) } else if placed.contains(where: { !isFresh($0) }) { legend.padding(12) } }
            .modifier(MapFurniture(remote: remote, all: "Show All", isEmpty: placed.isEmpty))
            .overlay { if placed.isEmpty { Text(crafts.allSatisfy(isQuiet) ? "No plane was heard in the last five minutes. Those heard in the last hour are listed below, greyed." : model.crafts.whyNowhere).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 340).padding(10).background(.regularMaterial, in: .rect(cornerRadius: 6)) } }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) { Circle().fill(Color.accentColor).frame(width: 8, height: 8); Text("Heard just now") }
            HStack(spacing: 5) { Circle().stroke(Color.accentColor, lineWidth: 2).frame(width: 8, height: 8); Text("Where it was some minutes ago") }
        }
        .font(.caption).padding(.horizontal, 8).padding(.vertical, 5).background(.background.opacity(0.85), in: .rect(cornerRadius: 6))
    }

    private func card(_ c: Craft) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(c.title).font(.headline).textSelection(.enabled); Spacer(minLength: 12); Button("Close", systemImage: "xmark") { chosen = nil }.labelStyle(.iconOnly).buttonStyle(.borderless) }
            if let t = c.type { Text(t) }
            if c.name != nil { Text(c.kind == .plane ? "Number \(c.id), which belongs to the aircraft and never changes" : "Number \(c.id)").fixedSize(horizontal: false, vertical: true) }
            if let call = c.call { Text("Call sign \(call)") }
            if let d = c.doing { Text(d) }
            if let d = c.destination { Text("Going to \(d)") }
            if let way = c.way { Text(way) }
            if let a = c.away {
                Text("\(kilometres(a.distance)) from \(model.harbour?.name ?? "you"), to the \(Compass.name(a.direction))")
                if model.place?.name != nil, !model.isDemo { SettingsLink { Text("Set My Place") }.controlSize(.small) }
            }
            if c.isLost { Text(c.placed.map { "Since \(clock($0)) it says it doesn’t know where it is." } ?? "It says it doesn’t know where it is.").fixedSize(horizontal: false, vertical: true) }
            if let v = c.climb, abs(v) >= 1 { Text(String(format: "%@ %.0f m a second", v > 0 ? "Climbing" : "Descending", abs(v))) }
            Since(date: c.lastSeen) { Text("\(c.messages) \(c.messages == 1 ? "message" : "messages"), the last one \(ago(c.lastSeen))") }
            if c.kind == .plane, !model.isDemo { PlaneFactsView(craft: c) }
            if !model.isDemo { LinkRow(links: c.links) }
        }
        .font(.callout).padding(12).frame(maxWidth: 260, alignment: .leading).background(.regularMaterial, in: .rect(cornerRadius: 8))
    }

    private var table: some View {
        let all = crafts.sorted(using: order)
        return Table(all.filter { !isQuiet($0) } + all.filter(isQuiet), selection: $chosen, sortOrder: $order) {
            TableColumn("Name", value: \.title) { c in
                HStack(spacing: 6) {
                    Text(c.title).fontWeight(.semibold)
                    if isQuiet(c) { Text("Last seen \(ago(c.lastSeen))") }
                }
                .foregroundStyle(ink(c))
            }
            .width(min: 90, ideal: 200)
            TableColumn("Kind", value: \.sortType) { c in Text(c.type ?? (c.kind == .mark ? "Buoy or station on land" : "")).foregroundStyle(.secondary) }.width(min: 80, ideal: 130)
            if kind == .planes {
                TableColumn("Height", value: \.sortHeight) { c in Text(c.isOnGround ? "On the ground" : c.height.map { "\(Int($0).formatted()) m" } ?? "").monospacedDigit().help(c.height.map { "\(Int(($0 / 0.3048 / 25).rounded()) * 25) feet" } ?? "").foregroundStyle(ink(c)) }.width(min: 70, ideal: 90)
            } else {
                TableColumn("Going to", value: \.sortDestination) { c in Text(c.destination ?? "").foregroundStyle(ink(c)) }.width(min: 80, ideal: 140)
            }
            TableColumn("Distance", value: \.sortDistance) { c in Text(c.away.map { kilometres($0.distance) } ?? "").monospacedDigit().help(c.away.map { "To the \(Compass.name($0.direction)) of \(model.harbour?.name ?? "you")" } ?? (c.isLost ? "It says it doesn’t know where it is." : "It hasn’t said where it is.")).foregroundStyle(ink(c)) }.width(min: 65, ideal: 80)
            TableColumn("Speed", value: \.sortSpeed) { c in Text(c.speed.map { kind == .planes ? "\(Int($0)) km/h" : String(format: "%.1f knots", $0 / 1.852) } ?? "").monospacedDigit().foregroundStyle(ink(c)) }.width(min: 70, ideal: 90)
            TableColumn("Direction") { c in Text(c.course.map(Compass.name) ?? "").foregroundStyle(ink(c)) }.width(min: 70, ideal: 90)
            TableColumn("Strength", value: \.snr) { c in Text("\(Int(c.snr)) dB").monospacedDigit().foregroundStyle(ink(c)) }.width(min: 60, ideal: 70)
        }
    }
}

/// Other sites that know more about something on a map.
struct LinkRow: View {
    let links: [(name: String, url: URL)]
    var body: some View {
        if !links.isEmpty { HStack(spacing: 12) { ForEach(links, id: \.name) { Link($0.name, destination: $0.url).help("Opens \($0.url.host() ?? "") in your browser") } }.font(.caption) }
    }
}

extension Craft {
    var title: String { name ?? id }
    var sortType: String { type ?? "" }
    var sortHeight: Double { isOnGround ? -1 : height ?? -2 }
    var sortDestination: String { destination ?? "" }
    var sortSpeed: Double { speed ?? -1 }
    /// Those that haven't said where they are come last.
    var sortDistance: Double { away?.distance ?? .infinity }
    /// Speed, direction and height in one line.
    var way: String? {
        let parts = [speed.map { v in kind == .plane ? "\(Int(v)) km/h" : String(format: "%.1f knots", v / 1.852) }, course.map { "towards the \(Compass.name($0))" }, isOnGround ? "on the ground" : height.map { "\(Int($0).formatted()) m high" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
