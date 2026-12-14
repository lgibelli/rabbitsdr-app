import SwiftUI

/// Beacons and time signals: where they stand, and which of them get through.
struct BeaconPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage("beaconMap") private var showsMap = true
    @State private var chosen: String?
    @State private var remote = WorldMap.Remote()

    var body: some View {
        let all = Beacons.places(model.signals, project: model.project)
        VStack(spacing: 0) {
            HStack {
                Text(summary(all)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Toggle("Map", isOn: $showsMap).toggleStyle(.button)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            Divider()
            if showsMap {
                map(all).frame(maxWidth: .infinity, minHeight: 90, maxHeight: .infinity)
                Divider()
                SignalList().frame(minHeight: 90, maxHeight: 250)
            } else {
                MapView().padding([.horizontal, .top], 16)
                SignalList()
            }
        }
    }

    private func summary(_ all: [Beacon]) -> String {
        let heard = all.count { $0.heard != nil }
        // Named, but nobody knows where they are.
        let lost = model.signals.filter { $0.category == .beacon && $0.mode == .am && $0.station.map { s in !all.contains { $0.id == s } } == true && ($0.hz > 108e6 || $0.hz < 1.8e6) }.compactMap(\.station)
        var t = heard == 0 ? "No beacon with a known place received yet" : "\(heard) \(heard == 1 ? "beacon" : "beacons") received"
        if !lost.isEmpty { t += ". The place of \(lost.prefix(4).joined(separator: ", "))\(lost.count > 4 ? " and \(lost.count - 4) more" : "") isn’t in the list of aircraft beacons." }
        return t
    }

    private func map(_ all: [Beacon]) -> some View {
        WorldMap(places: all.map { .init(id: $0.id, latitude: $0.latitude, longitude: $0.longitude, filled: $0.heard != nil, rank: $0.heard?.timeIntervalSince1970 ?? 0) }, lines: [], chosen: $chosen, remote: remote)
            .overlay(alignment: .topLeading) { if let b = all.first(where: { $0.id == chosen }) { card(b).padding(12) } else { legend.padding(12) } }
            .modifier(MapFurniture(remote: remote, all: "Show All Beacons", isEmpty: all.isEmpty))
    }

    private var legend: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) { Circle().fill(Color.accentColor).frame(width: 8, height: 8); Text("Received") }
            HStack(spacing: 5) { Circle().stroke(Color.accentColor, lineWidth: 2).frame(width: 8, height: 8); Text("Not received yet") }
        }
        .font(.caption).padding(.horizontal, 8).padding(.vertical, 5).background(.background.opacity(0.85), in: .rect(cornerRadius: 6))
    }

    private func card(_ b: Beacon) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(b.id).font(.headline).textSelection(.enabled); InfoButton(about: .of(b)); Spacer(minLength: 12); Button("Close", systemImage: "xmark") { chosen = nil }.labelStyle(.iconOnly).buttonStyle(.borderless) }
            Text("\(b.kind.rawValue), \(b.place)")
            if let d = b.heard { Text("Received \(ago(d))" + (b.hz.map { " on \(megahertz($0))" } ?? "") + (b.snr.map { ", \(Int($0)) dB" } ?? "")) } else { Text("Not received yet") }
            if b.kind == .project { Text("Eighteen beacons share five frequencies and take turns, ten seconds each. The app listens for them every 40 minutes.").foregroundStyle(.secondary) }
        }
        .font(.callout).padding(12).frame(maxWidth: 300, alignment: .leading).background(.regularMaterial, in: .rect(cornerRadius: 8))
    }
}
