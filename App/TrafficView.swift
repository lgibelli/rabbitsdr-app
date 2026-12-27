import SwiftUI

/// The messages, with a map of who was heard where and who talks to whom.
struct MessagesPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage("map") private var showsMap = true
    @AppStorage("mapSpan") private var span = Span.day
    @State private var band = ""
    @State private var chosen: String?
    /// The list shows everything. Only when asked does it keep to the station picked on the map.
    @State private var onlyChosen = false
    /// The stations of the message clicked last, when none of them said where it is.
    @State private var unplaced: [String] = []
    @State private var unplacedFT8 = false
    @State private var remote = WorldMap.Remote()
    @State private var now = Date()
    /// Newest message already shown flying.
    @State private var flown: UUID?

    enum Span: String, CaseIterable, Identifiable {
        case quarter = "Last 15 minutes", hour = "Last hour", day = "Last day", week = "Last week", all = "Everything"
        var id: String { rawValue }
        var start: Date { switch self { case .quarter: Date(timeIntervalSinceNow: -900); case .hour: Date(timeIntervalSinceNow: -3_600); case .day: Date(timeIntervalSinceNow: -86_400); case .week: Date(timeIntervalSinceNow: -7 * 86_400); case .all: .distantPast } }
    }

    private nonisolated static func band(_ m: Message) -> String { m.isBulletin || m.kind == .mesh ? m.kind.rawValue : BandPlan.band(at: m.hz)?.name ?? "" }

    /// What was asked for, and what the page shows of it. With thousands of messages that takes a while to work out, so it
    /// happens away from the main thread, and until then the page stays as it was.
    private struct Question: Equatable { var newest: UUID?, count: Int, band: String, span: Span, now: Date }
    private struct Answer { var traffic: Traffic, bands: [String], messages: [Message], band: String, span: Span }
    @State private var answer: Answer?
    /// Several may be worked out at the same time, and an older one can be ready later.
    private final class Order { var asked = 0, shown = 0 }
    @State private var order = Order()
    private var question: Question { Question(newest: model.messages.first?.id, count: model.messages.count, band: band, span: span, now: now) }
    private nonisolated static func work(_ all: [Message], _ band: String, _ span: Span) async -> Answer {
        let start = span.start, recent = all.filter { $0.time >= start }, names = recent.map(Self.band)
        return Answer(traffic: Traffic(all, since: start) { band.isEmpty || Self.band($0) == band }, bands: Set(names).sorted { $0.localizedStandardCompare($1) == .orderedAscending },
                      messages: band.isEmpty ? recent : zip(recent, names).filter { $0.1 == band }.map(\.0), band: band, span: span)
    }
    /// `all` is what it was worked out from. What came since then flies with the next one.
    private func show(_ new: Answer, of all: [Message]) {
        let old = answer
        answer = new
        if !band.isEmpty, !new.bands.contains(band) { band = "" }
        // Once there is something else to show, the map goes there.
        if let old, old.band != new.band || old.span != new.span { DispatchQueue.main.async { remote.fit() } }
        let late = flown == nil ? [] : all.prefix { $0.id != flown }.prefix(40).filter { m in
            Date().timeIntervalSince(m.time) < 60 && (new.band.isEmpty || Self.band(m) == new.band) && (chosen == nil || takesPart(chosen!, m))
        }
        flown = all.first?.id
        if !late.isEmpty { remote.fly(new.traffic.flights(late)) }
    }

    var body: some View {
        Group { if let answer { page(answer) } else { Color.clear } }
            .onAppear {
                guard let e = model.arrive(.message) else { return }
                if e.time < span.start { span = .all }
                if model.messages.contains(where: { takesPart(e.about, $0) }) { chosen = e.about }
            }
            .task(id: question) {
                order.asked += 1
                let mine = order.asked, all = model.messages, isDemo = model.isDemo
                let new = await Task.detached(priority: .userInitiated) { [band, span] in await Self.work(all, band, span) }.value
                // Also when more has come in the meantime, or on a busy band the page would never catch up.
                guard mine > order.shown, new.band == band, new.span == span, model.isDemo == isDemo else { return }
                order.shown = mine
                show(new, of: all)
            }
            // Old stations leave and orange lines turn blue also when nothing new arrives.
            .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(15)); now = Date() } }
    }

    private func page(_ a: Answer) -> some View {
        let traffic = a.traffic, bands = a.bands, only = onlyChosen ? chosen : nil, list = only.map { c in a.messages.filter { takesPart(c, $0) } } ?? a.messages
        return VStack(spacing: 0) {
            TwoLines {
                Text(summary(traffic)).foregroundStyle(.secondary).lineLimit(1)
            } second: {
                HStack {
                    Picker("Band", selection: $band) { Text("All bands").tag(""); ForEach(bands, id: \.self) { Text($0).tag($0) } }.labelsHidden().frame(minWidth: 90)
                    Picker("Time", selection: $span) { ForEach(Span.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
                    let replay = Button("Replay", systemImage: "play") { remote.fly(traffic.flights(list.prefix(60))) }.disabled(!showsMap || traffic.stations.isEmpty)
                        .help("Show the last messages once more, flying from station to station")
                    ViewThatFits(in: .horizontal) { replay.fixedSize(); replay.labelStyle(.iconOnly).fixedSize() }
                    Toggle("Map", isOn: $showsMap).toggleStyle(.button).fixedSize()
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            if let only {
                HStack {
                    Text("Only the messages to and from \(only)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Show All") { onlyChosen = false }
                }
                .padding(.horizontal, 16).padding(.vertical, 6).background(.quaternary.opacity(0.4))
                Divider()
            }
            if showsMap {
                VSplitView {
                    map(traffic).frame(maxWidth: .infinity, minHeight: 110, idealHeight: 420, maxHeight: .infinity)
                    table(list, traffic).frame(maxWidth: .infinity, minHeight: 90, idealHeight: 240, maxHeight: .infinity)
                }
            } else { table(list, traffic).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .onChange(of: band) { chosen = nil; unplaced = [] }
        .onChange(of: traffic.stations[chosen ?? ""] == nil) { _, gone in if gone { chosen = nil } }
        .onChange(of: chosen) { _, c in onlyChosen = false; if c != nil { unplaced = [] }; if let c { remote.fly(traffic.flights(a.messages.lazy.filter { takesPart(c, $0) }.prefix(12))) } }
    }

    /// An empty page while older messages are waiting looks as if nothing had ever been read.
    @ViewBuilder private func table(_ list: [Message], _ t: Traffic) -> some View {
        if list.isEmpty, let last = model.messages.first {
            ContentUnavailableView {
                Label(band.isEmpty ? "Nothing in the \(span.rawValue.lowercased())" : "Nothing here in the \(span.rawValue.lowercased())", systemImage: "text.bubble")
            } description: { Text(model.messages.count == 1 ? "There is one older message, from \(clock(last.time))." : "There are \(model.messages.count) older messages, the latest from \(clock(last.time)).") }
            actions: {
                let wider = Span.allCases.first { $0.start < last.time } ?? .all
                Button("Show \(wider == .all ? "Everything" : "the \(wider.rawValue)")") { band = ""; span = wider }
            }
        } else { MessagesView(messages: list) { pick($0, t) } }
    }

    private func summary(_ t: Traffic) -> String {
        let n = t.stations.count, l = t.links.count
        if n == 0 { return t.unplaced == 0 ? (model.messages.isEmpty ? "No stations yet" : "No stations in this time") : "\(t.unplaced) \(t.unplaced == 1 ? "station" : "stations"), none of them said where it is" }
        let rough = t.stations.values.count { $0.country != nil }
        return "\(n) \(n == 1 ? "station" : "stations") on the map, \(l) \(l == 1 ? "exchange" : "exchanges")" + (rough == 0 ? "" : rough == n ? ", only their countries known" : ", \(rough) only by country")
            + (t.unplaced > 0 ? ". \(t.unplaced) more didn’t say where they are." : "")
    }

    private func takesPart(_ call: String, _ m: Message) -> Bool { m.from == call || m.thing == call || m.exchange?.from == call || m.exchange?.to == call }
    /// A click on a message picks out the station that sent it on the map, or else the one it was sent to. If neither said
    /// where it is, the map shows everything and says why they're missing. Weather and warnings have no such stations.
    private func pick(_ m: Message, _ t: Traffic) {
        guard !m.isBulletin, ![.mesh, .outside].contains(m.kind), !m.text.isEmpty else { return }
        let calls = [m.exchange?.from, m.exchange?.to, m.from, m.to].compactMap { $0 }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if let c = calls.first(where: { t.stations[$0] != nil }) { unplaced = []; if c != chosen { chosen = c } }
        else { chosen = nil; unplaced = calls; unplacedFT8 = m.kind == .ft8 || m.kind == .ft4 }
    }

    private func map(_ t: Traffic) -> some View {
        // One station picked out: only that one and those it talked to. One that isn't on the map hides nothing.
        let group = chosen.flatMap { t.stations[$0] == nil ? nil : t.contacts[$0, default: []].union([$0]) }
        let places = t.stations.values.filter { group?.contains($0.call) ?? true }.sorted { $0.call < $1.call }.map { s in
            WorldMap.Place(id: s.call, latitude: s.latitude, longitude: s.longitude, filled: s.heard != nil, rough: s.country != nil, rank: s.heard?.timeIntervalSince1970 ?? 0)
        }
        let lines = t.links.prefix(400).filter { chosen == nil || $0.a == chosen || $0.b == chosen }.map { l in
            let age = now.timeIntervalSince(l.last), fresh = age < 45
            return WorldMap.Line(from: l.a, to: l.b, fresh: fresh, opacity: fresh || chosen != nil ? 0.95 : max(0.3, 0.8 - age / 7_200))
        }
        return WorldMap(places: places, lines: lines, chosen: $chosen, remote: remote)
            .overlay(alignment: .topLeading) {
                if let c = chosen, let s = t.stations[c] { card(s, t).padding(12) }
                else {
                    VStack(alignment: .leading, spacing: 6) {
                        if !t.stations.isEmpty { legend(rough: t.stations.values.contains { $0.country != nil }) }
                        if !unplaced.isEmpty { missing }
                    }
                    .padding(12)
                }
            }
            .modifier(MapFurniture(remote: remote, all: "Show All Stations", isEmpty: t.stations.isEmpty))
    }

    /// Why the stations of the message just clicked aren't on the map.
    private var missing: some View {
        let names = unplaced.count == 1 ? unplaced[0] : unplaced.dropLast().joined(separator: ", ") + " and " + unplaced.last!
        return Text("\(names) didn’t say where \(unplaced.count == 1 ? "it is, so it isn’t" : "they are, so they aren’t") on the map." + (unplacedFT8 ? " FT8 stations send their locator when they call CQ or first answer, not in the rest of a contact." : ""))
            .font(.caption).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 340, alignment: .leading)
            .padding(.horizontal, 8).padding(.vertical, 5).background(.background.opacity(0.85), in: .rect(cornerRadius: 6))
    }

    private func legend(rough: Bool) -> some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) { Capsule().fill(.orange).frame(width: 18, height: 3); Text("Just now") }
            HStack(spacing: 5) { Capsule().fill(Color.accentColor).frame(width: 18, height: 3); Text("Earlier") }
            HStack(spacing: 5) { Circle().stroke(Color.accentColor, lineWidth: 2).frame(width: 8, height: 8); Text("Called by others, not heard here") }
            if rough {
                HStack(spacing: 5) { Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(Color.accentColor); Text("Only the country is known") }
                    .help("It sent no locator. The first letters of its call sign tell which country gave it out, so it is somewhere in that country, not exactly here.")
            }
        }
        .font(.caption).padding(.horizontal, 8).padding(.vertical, 5).background(.background.opacity(0.85), in: .rect(cornerRadius: 6))
    }

    private func card(_ s: Traffic.Station, _ t: Traffic) -> some View {
        let partners = t.contacts[s.call, default: []].sorted { (t.stations[$0] == nil ? 1 : 0, $0) < (t.stations[$1] == nil ? 1 : 0, $1) }, unknown = partners.filter { t.stations[$0] == nil }.count
        return VStack(alignment: .leading, spacing: 4) {
            HStack { Text(s.call).font(.headline).textSelection(.enabled); Spacer(minLength: 12); Button("Close", systemImage: "xmark") { chosen = nil }.labelStyle(.iconOnly).buttonStyle(.borderless) }
            if let q = s.square { Text("Somewhere in locator square \(q)") }
            else if s.country != nil { Text("Somewhere in \(CallSign.country(s.call) ?? "its country"): it sent no locator, but its call sign tells the country.").fixedSize(horizontal: false, vertical: true) }
            else { Text(String(format: "%.3f°, %.3f°", s.latitude, s.longitude)) }
            if let d = s.heard { Since(date: d) { Text("Heard \(ago(d))" + (s.hz.map { " on \(String(format: "%.3f", $0 / 1e6)) MHz" } ?? "") + (s.snr.map { ", \(Int($0)) dB" } ?? "")) } } else { Text("Not heard here, only called by others") }
            LinkRow(links: CallSign.lookups(s.call))
            if !onlyChosen { Button("Only Its Messages") { onlyChosen = true }.controlSize(.small).padding(.top, 2).help("Keep the list to the messages to and from \(s.call)") }
            if !partners.isEmpty { Text("In contact with \(partners.prefix(6).joined(separator: ", "))" + (partners.count > 6 ? " and \(partners.count - 6) more" : "") + (unknown > 0 ? ". \(unknown) of them didn’t say where they are." : "")) }
        }
        .font(.callout).padding(12).frame(maxWidth: 280, alignment: .leading).background(.regularMaterial, in: .rect(cornerRadius: 8))
    }
}

/// Zoom buttons and the credit, the same on every map.
struct MapFurniture: ViewModifier {
    let remote: WorldMap.Remote, all: String, isEmpty: Bool
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                VStack(spacing: 6) {
                    Button("Zoom In", systemImage: "plus") { remote.zoom(2) }.help("Zoom in")
                    Button("Zoom Out", systemImage: "minus") { remote.zoom(0.5) }.help("Zoom out")
                    Button(all, systemImage: "arrow.up.left.and.arrow.down.right") { remote.fit() }.help(all).disabled(isEmpty)
                }
                .labelStyle(FixedIcon()).background(.background.opacity(0.85), in: .rect(cornerRadius: 6)).padding(12)
            }
            // OpenStreetMap asks for this credit, always visible, with a link to its licence.
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 8) {
                    Link("© OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    Link("Report a map issue", destination: URL(string: "https://www.openstreetmap.org/fixthemap")!)
                }
                .font(.caption).padding(.horizontal, 6).padding(.vertical, 3).background(.background.opacity(0.85), in: .rect(cornerRadius: 4))
                .padding(6)
            }
    }
}

private struct FixedIcon: LabelStyle { func makeBody(configuration c: Configuration) -> some View { c.icon.frame(width: 14, height: 14) } }
