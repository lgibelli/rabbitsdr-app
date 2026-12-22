import SwiftUI

/// Planes or ships around here, on a map and as a list. Planes can also be replayed as they flew.
struct CraftsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.isTight) private var isTight
    let kind: Craft.Traffic
    @State private var chosen: String?
    @State private var remote = WorldMap.Remote()
    @State private var order = [KeyPathComparator(\Craft.title)]
    @State private var replay: SkyReplay?

    private var crafts: [Craft] { replay?.crafts ?? model.crafts(kind) }
    /// The moment shown: now, or where the replay is.
    private var now: Date { replay?.clock ?? Date() }
    /// Planes not heard for five minutes. They stay for an hour, grey, last in the list and without a name on the map.
    private func isQuiet(_ c: Craft) -> Bool { AppModel.isQuiet(c, at: now) }
    private func ink(_ c: Craft) -> HierarchicalShapeStyle { isQuiet(c) ? .secondary : .primary }
    /// Between turns of the receiver, the others have flown on.
    private func isFresh(_ c: Craft) -> Bool { now.timeIntervalSince(c.lastSeen) < (kind == .planes ? 90 : 600) }

    var body: some View {
        VStack(spacing: 0) {
            ReceiverBar(job: kind == .planes ? .planes : .ships)
            if kind == .planes { SkyReplayBar(replay: $replay); Divider() }
            if let replay, replay.isEmpty { nothingToReplay(replay).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if crafts.isEmpty && replay == nil { empty.frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                VSplitView {
                    // What was heard some minutes ago fades also when nothing new arrives.
                    TimelineView(.periodic(from: .now, by: 15)) { _ in map }.frame(maxWidth: .infinity, minHeight: 140, idealHeight: 420, maxHeight: .infinity)
                    TimelineView(.periodic(from: .now, by: 15)) { _ in table }.frame(maxWidth: .infinity, minHeight: 110, idealHeight: 240, maxHeight: .infinity)
                }
            }
        }
        .onAppear { if let e = model.arrive(kind == .planes ? .plane : .ship) { chosen = e.about } }
        .onChange(of: crafts.contains { $0.id == chosen }) { _, there in if !there { chosen = nil } }
        .onChange(of: model.isDemo) { replay?.pause(); replay = nil }
        .onDisappear { replay?.pause() }
    }

    @ViewBuilder private var empty: some View {
        let job: Job = kind == .planes ? .planes : .ships
        if !model.canHear(job) {
            ContentUnavailableView("Planes need an RTL-SDR", systemImage: "airplane", description: Text("They send at 1090 MHz, and the Airspy HF+ stops at 260 MHz. With an RTL-SDR, also one beside the Airspy, you see them here on a map. What pilots say, the text messages and the beacons come in with either."))
        } else {
            let last = model.lastHeard(kind), noun = kind == .planes ? "plane" : "ship"
            ContentUnavailableView(last != nil ? "No \(noun) at the moment" : model.focus == job ? "Waiting for the first \(noun)" : "Nothing heard yet", systemImage: kind == .planes ? "airplane" : "ferry",
                                   description: Text((last.map { "The last one, \($0.title), was heard at \(clock($0.lastSeen)). The diary under Now keeps them all\(kind == .planes ? ", and Replay shows them flying again" : "").\n\n" } ?? "") + (kind == .planes
                                       ? "Every aircraft with the usual equipment sends several times a second. Their waves travel in straight lines, so an antenna at a window sees only part of the sky."
                                       : "Moving ships send every few seconds, those at anchor every three minutes. Far from the sea and from large rivers there is nothing to hear.")))
        }
    }

    private func nothingToReplay(_ r: SkyReplay) -> some View {
        let since = r.archive.firstDay().map(PlaneLog.start(ofDay:)).flatMap { $0 > r.start ? $0 : nil }
        return ContentUnavailableView("Nothing to replay", systemImage: "clock.arrow.circlepath",
                                      description: Text("No plane was heard in the last \(r.span.words)." + (since.map { " Where planes flew has been kept since \($0.formatted(date: .long, time: .omitted)), and from then on for a month." } ?? " Where planes fly is kept for a month, from the moment they are heard.")))
    }

    private var map: some View {
        // The grey ones first, so that those still around are drawn over them.
        let placed = crafts.filter { $0.latitude != nil }.sorted { (isQuiet($0) ? 0 : 1, $0.id) < (isQuiet($1) ? 0 : 1, $1.id) }
        let around = placed.filter { !isQuiet($0) }
        return WorldMap(places: placed.map { c in
                            let quiet = isQuiet(c)
                            return .init(id: c.id, latitude: c.latitude!, longitude: c.longitude!, filled: c.kind != .mark && isFresh(c), rank: quiet ? -1 : c.height ?? c.speed ?? 0,
                                         label: quiet && c.id != chosen ? "" : c.title, heading: c.kind == .mark ? nil : c.course, color: quiet ? .systemGray : .controlAccentColor)
                        },
                        lines: [], trails: (chosen.flatMap { id in placed.filter { $0.id == id } } ?? around).map { $0.track.map { ($0.latitude, $0.longitude) } },
                        chosen: $chosen, remote: remote, closest: 110,
                        // A replay keeps everywhere planes flew in sight; live, it follows those still around.
                        area: replay.map { $0.area } ?? (around.isEmpty ? nil : around.map { ($0.latitude!, $0.longitude!) }))
            .overlay(alignment: .topLeading) { if let c = crafts.first(where: { $0.id == chosen }) { card(c).padding(12) } else if placed.contains(where: { !isFresh($0) }) { legend(placed).padding(12) } }
            .modifier(MapFurniture(remote: remote, all: "Show All", isEmpty: placed.isEmpty))
            .overlay {
                if placed.isEmpty, replay?.isReading != true {
                    Text(replay.map { "Nothing was heard at \(clock($0.clock)). Press play, or click where the bars below the buttons are." } ?? model.crafts.whyNowhere)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 340).padding(10).background(.regularMaterial, in: .rect(cornerRadius: 6))
                }
            }
    }

    private func legend(_ placed: [Craft]) -> some View {
        HStack(spacing: 14) {
            if placed.contains(where: isFresh) { HStack(spacing: 5) { Circle().fill(Color.accentColor).frame(width: 8, height: 8); Text("Heard just now") } }
            if placed.contains(where: { !isFresh($0) && !isQuiet($0) }) { HStack(spacing: 5) { Circle().stroke(Color.accentColor, lineWidth: 2).frame(width: 8, height: 8); Text("Where it was some minutes ago") } }
            if placed.contains(where: isQuiet) { HStack(spacing: 5) { Circle().fill(Color.gray).frame(width: 8, height: 8); Text("Silent for five minutes or more") } }
        }
        .font(.caption).padding(.horizontal, 8).padding(.vertical, 5).background(.background.opacity(0.85), in: .rect(cornerRadius: 6))
    }

    /// Its name stays at the top. What follows scrolls when the map is too short for all of it, rather than squeezing the photo.
    private func card(_ c: Craft) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(c.title).font(.headline).textSelection(.enabled); Spacer(minLength: 12); Button("Close", systemImage: "xmark") { chosen = nil }.labelStyle(.iconOnly).buttonStyle(.borderless) }
            ViewThatFits(in: .vertical) {
                about(c)
                ScrollView { about(c) }
            }
        }
        .font(.callout).padding(12).frame(maxWidth: 260, alignment: .leading).background(.regularMaterial, in: .rect(cornerRadius: 8))
    }

    private func about(_ c: Craft) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let t = c.type { Text(t) }
            if c.name != nil { Text(c.kind == .plane ? "Number \(c.id), which belongs to the aircraft and never changes" : "Number \(c.id)") }
            if let call = c.call { Text("Call sign \(call)") }
            if let d = c.doing { Text(d) }
            if let d = c.destination { Text("Going to \(d)") }
            if let way = c.way { Text(way) }
            if let a = c.away {
                Text("\(kilometres(a.distance)) from \(model.harbour?.name ?? "you"), to the \(Compass.name(a.direction))")
                if model.place?.name != nil, !model.isDemo { SettingsButton(title: "Set My Place", tab: .general).controlSize(.small) }
            }
            if c.isLost { Text(c.placed.map { "Since \(clock($0)) it says it doesn’t know where it is." } ?? "It says it doesn’t know where it is.") }
            else if c.kind == .plane, c.latitude == nil, c.unread > 0 { Text("\(Craft.halves(true)) \(c.unread) \(c.unread == 1 ? "has" : "have") come through so far.") }
            if let v = c.climb, abs(v) >= 1 { Text(String(format: "%@ %.0f m a second", v > 0 ? "Climbing" : "Descending", abs(v))) }
            if let r = replay {
                Text(r.clock.timeIntervalSince(c.lastSeen) < 5 ? "Heard at this moment" : "Last heard at \(c.lastSeen.formatted(date: .omitted, time: .standard)), \(ago(c.lastSeen, at: r.clock))")
            } else {
                Since(date: c.lastSeen) { Text("\(c.messages) \(c.messages == 1 ? "message" : "messages"), the last one \(ago(c.lastSeen))") }
            }
            if c.kind == .plane, !model.isDemo { PlaneFactsView(craft: c) }
            if !model.isDemo { LinkRow(links: c.links) }
        }
        // Every line at its full height, so that nothing is cut or squeezed: if they don't all fit, the card scrolls.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var table: some View {
        let all = crafts.sorted(using: order), now = now
        return Table(all.filter { !isQuiet($0) } + all.filter(isQuiet), selection: $chosen, sortOrder: $order) {
            TableColumn("Name", value: \.title) { c in
                HStack(spacing: 6) {
                    Text(c.title).fontWeight(.semibold)
                    if isQuiet(c) { Text("Last seen \(ago(c.lastSeen, at: now))") }
                }
                .foregroundStyle(ink(c))
            }.width(min: 90)
            if !isTight {
                TableColumn("Kind", value: \.sortType) { c in Text(c.type ?? (c.kind == .mark ? "Buoy or station on land" : "")).foregroundStyle(.secondary) }.width(min: 80, ideal: 130)
            }
            if kind == .planes {
                TableColumn("Height", value: \.sortHeight) { c in Text(c.isOnGround ? "On the ground" : c.height.map { "\(Int($0).formatted()) m" } ?? "").monospacedDigit().help(c.height.map { "\(Int(($0 / 0.3048 / 25).rounded()) * 25) feet" } ?? "").foregroundStyle(ink(c)) }.width(min: 70, ideal: 90)
            } else {
                TableColumn("Going to", value: \.sortDestination) { c in Text(c.destination ?? "").foregroundStyle(ink(c)) }.width(min: 80, ideal: 140)
            }
            TableColumn("Distance", value: \.sortDistance) { c in Text(c.away.map { kilometres($0.distance) } ?? "").monospacedDigit().help(c.away.map { "To the \(Compass.name($0.direction)) of \(model.harbour?.name ?? "you")" } ?? (c.isLost ? "It says it doesn’t know where it is." : "It hasn’t said where it is.")).foregroundStyle(ink(c)) }.width(min: 65, ideal: 80)
            TableColumn("Speed", value: \.sortSpeed) { c in Text(c.speed.map { kind == .planes ? "\(Int($0)) km/h" : String(format: "%.1f knots", $0 / 1.852) } ?? "").monospacedDigit().foregroundStyle(ink(c)) }.width(min: 70, ideal: 90)
            if !isTight {
                TableColumn("Direction") { c in Text(c.course.map(Compass.name) ?? "").foregroundStyle(ink(c)) }.width(min: 70, ideal: 90)
                TableColumn("Strength", value: \.snr) { c in Text("\(Int(c.snr)) dB").monospacedDigit().foregroundStyle(ink(c)) }.width(min: 60, ideal: 70)
            }
        }
        .id(isTight)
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
