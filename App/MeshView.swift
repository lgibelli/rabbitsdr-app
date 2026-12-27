import SwiftUI

/// The stations and messages of a MeshCore network, as a MeshCore radio on USB hears them.
struct MeshPage: View {
    enum Part: String, CaseIterable { case messages = "Messages", stations = "Stations" }
    @Environment(AppModel.self) private var model
    @Environment(\.isTight) private var isTight
    @AppStorage("meshPart") private var part = Part.messages
    @State private var chosen: String?
    @State private var remote = WorldMap.Remote()
    @State private var order = [KeyPathComparator(\MeshCore.Station.sortHeard, order: .reverse)]
    @State private var devices: [SerialDevice] = []

    private var mesh: MeshRadio { model.mesh }
    private var stations: [MeshCore.Station] { mesh.stations }
    private var messages: [Message] { model.messages.filter { $0.kind == .mesh } }

    var body: some View {
        let messages = messages
        VStack(spacing: 0) {
            // The time since the last packet goes on also when nothing arrives.
            TimelineView(.periodic(from: .now, by: 5)) { _ in bar }
            if !model.isDemo { Divider(); TimelineView(.periodic(from: .now, by: 5)) { _ in DecoderBar() } }
            Divider()
            if stations.isEmpty && messages.isEmpty { empty.frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                VSplitView {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in map }.frame(maxWidth: .infinity, minHeight: 140, idealHeight: 380, maxHeight: .infinity)
                    VStack(spacing: 0) {
                        HStack { PartPicker(part: $part) { $0 == .messages ? messages.count : stations.count }; Spacer() }.padding(.horizontal, 16).padding(.vertical, 6)
                        if part == .messages {
                            MessagesView(messages: messages, waiting: "No messages yet", detail: "Messages on the channels your radio knows, and those written to it, appear here.") { m in chosen = stations.first { $0.name == m.from }?.id }
                        } else { table }
                    }
                    .frame(maxWidth: .infinity, minHeight: 130, idealHeight: 280, maxHeight: .infinity)
                }
            }
        }
        .onAppear { if let e = model.arrive(.message) { part = .messages; chosen = stations.first { "MeshCore \($0.name)" == e.about }?.id } }
        .task(id: mesh.device) { while !Task.isCancelled, mesh.device == nil, !model.isDemo { devices = SerialDevice.connected; try? await Task.sleep(for: .seconds(2)) } }
    }

    // MARK: The radio

    private var bar: some View {
        HStack(spacing: 10) {
            Circle().fill(mesh.state == .listening ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary.opacity(0.6))).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(words).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if mesh.device != nil { Button("Disconnect") { mesh.disconnect() }.help("Stop listening to this radio. What was heard stays.") }
            else if !model.isDemo, !(stations.isEmpty && messages.isEmpty) { ForEach(devices) { connect($0) } }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).background(.quaternary.opacity(0.4))
    }
    private func connect(_ d: SerialDevice) -> some View { Button("Connect \(d.name)") { mesh.choose(d) }.help(d.path) }
    private var words: String {
        let name = mesh.device?.name ?? "The radio"
        switch mesh.state {
        case .none: return "No MeshCore radio is connected."
        case .away: return "\(name) isn’t plugged in. The app listens to it again as soon as it is."
        case .connecting: return "Asking \(name) what it knows…"
        case .silent: return "\(name) doesn’t answer. Is it a MeshCore radio with the firmware called USB companion? With the one for Bluetooth it doesn’t talk over the cable."
        case .failed(let why): return "\(name) can’t be listened to. \(why) The app tries again every ten seconds."
        case .listening:
            guard let r = mesh.radio else { return "Listening." }
            let heard = mesh.packets.last.map { "\(mesh.packets.count) \(mesh.packets.count == 1 ? "packet" : "packets") heard, the last one \(ago($0))." } ?? "Nothing heard yet."
            return "\(r.name.isEmpty ? name : "“\(r.name)”") listens at \(megahertz(r.hz)), \(String(format: "%g", r.width / 1_000)) kHz wide, spreading factor \(r.spreading). \(heard)"
        }
    }

    @ViewBuilder private var empty: some View {
        if mesh.state != .none, mesh.state != .listening {
            // What is wrong, and what helps, is on the line above.
            ContentUnavailableView(mesh.state == .connecting ? "One moment" : "Waiting for the radio", systemImage: "cable.connector")
        } else if mesh.state == .listening || model.isHandedOver {
            ContentUnavailableView("Nothing heard yet", systemImage: "point.3.connected.trianglepath.dotted", description: Text("Repeaters announce themselves once or twice a day, or even less often, and people’s radios only when their owner wants, so the map fills slowly. If nothing comes at all, compare the radio’s settings with those others use where you are: frequency, width and spreading factor all have to match."))
        } else {
            ContentUnavailableView {
                Label("MeshCore needs a radio of its own", systemImage: "point.3.connected.trianglepath.dotted")
            } description: {
                Text("These networks use LoRa, which your receiver can’t read. A small MeshCore radio on USB can, and the app shows what it hears, beside everything else. It needs the firmware called USB companion.\n\nThe app only listens: it never sends, and it leaves the radio’s settings alone. Messages that wait in the radio move here, so another program won’t get them any more.")
            } actions: {
                if devices.isEmpty { Text("No radio is plugged in at the moment.").foregroundStyle(.secondary) }
                ForEach(devices) { connect($0) }
            }
        }
    }

    // MARK: The map and the list

    private func isFresh(_ s: MeshCore.Station) -> Bool { s.heard.map { Date().timeIntervalSince($0) < 86_400 } ?? false }

    private var map: some View {
        let placed = stations.filter { $0.latitude != nil }
        return WorldMap(places: placed.map { .init(id: $0.id, latitude: $0.latitude!, longitude: $0.longitude!, filled: isFresh($0), rank: $0.heard?.timeIntervalSince1970 ?? 0, label: $0.title) },
                        lines: [], chosen: $chosen, remote: remote, closest: 110)
            .overlay(alignment: .topLeading) { if let s = stations.first(where: { $0.id == chosen }) { card(s).padding(12) } else if !placed.allSatisfy(isFresh) { legend.padding(12) } }
            .modifier(MapFurniture(remote: remote, all: "Show All Stations", isEmpty: placed.isEmpty))
            .overlay {
                if placed.isEmpty { Text(stations.isEmpty ? "No station has announced itself yet." : "None of the stations heard says where it is.").padding(10).background(.regularMaterial, in: .rect(cornerRadius: 6)) }
            }
    }
    private var legend: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) { Circle().fill(Color.accentColor).frame(width: 8, height: 8); Text("Heard in the last day") }
            HStack(spacing: 5) { Circle().stroke(Color.accentColor, lineWidth: 2).frame(width: 8, height: 8); Text("Heard earlier, or only known to the radio") }
        }
        .font(.caption).padding(.horizontal, 8).padding(.vertical, 5).background(.background.opacity(0.85), in: .rect(cornerRadius: 6))
    }
    private func card(_ s: MeshCore.Station) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(s.title).font(.headline).textSelection(.enabled); Spacer(minLength: 12); Button("Close", systemImage: "xmark") { chosen = nil }.labelStyle(.iconOnly).buttonStyle(.borderless) }
            Text(s.kind.title)
            if let y = s.latitude, let x = s.longitude, let here = model.harbour {
                let a = here.away(y, x)
                Text("\(kilometres(a.distance)) from \(here.name ?? "you"), to the \(Compass.name(a.direction))")
            } else if s.latitude == nil { Text("It doesn’t say where it is.") }
            if let d = s.heard { Since(date: d) { Text("Announced itself \(ago(d))" + (s.way.map { ", heard \($0)" } ?? "")) } } else { Text("Known to the radio from before. The app hasn’t heard it yet.") }
            if let v = s.snr { Text(((s.hops ?? 0) > 0 ? "The last repeater was \(abs(Int(v))) dB " : "\(abs(Int(v))) dB ") + (v < 0 ? "below" : "above") + " the noise" + (s.rssi.map { ", \($0) dBm" } ?? "")) }
            Text("Number \(s.id.prefix(12))…").foregroundStyle(.secondary).help(s.id)
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true).padding(12).frame(maxWidth: 280, alignment: .leading).background(.regularMaterial, in: .rect(cornerRadius: 8))
    }

    private var table: some View {
        Table(stations.sorted(using: order), selection: $chosen, sortOrder: $order) {
            TableColumn("Name", value: \.title) { Text($0.title).fontWeight(.semibold) }.width(min: 90)
            if !isTight { TableColumn("Kind", value: \.kind.title) { Text($0.kind.title).foregroundStyle(.secondary) }.width(min: 80, ideal: 120) }
            TableColumn("Distance") { s in Text(model.harbour.flatMap { here in s.latitude.map { kilometres(here.away($0, s.longitude!).distance) } } ?? "").monospacedDigit() }.width(min: 60, ideal: 80)
            TableColumn("Way", value: \.sortHops) { Text($0.way?.onlyFirst ?? "") }.width(min: 80, ideal: 130)
            if !isTight { TableColumn("Strength", value: \.sortStrength) { s in Text(s.snr.map { "\(Int($0)) dB" } ?? "").monospacedDigit() }.width(min: 60, ideal: 70) }
            TableColumn("Last heard", value: \.sortHeard) { s in if let d = s.heard { Since(date: d) { Text(ago(d)) } } else { Text("Not yet").foregroundStyle(.secondary) } }.width(min: 90, ideal: 130)
        }
        .id(isTight)
    }
}

/// For somebody who runs a decoder of their own: the receiver works for it until they end that.
private struct DecoderBar: View {
    @Environment(AppModel.self) private var model
    private var handover: Handover { model.handover }

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(model.isFeedingDecoder ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary.opacity(0.6))).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(words).fixedSize(horizontal: false, vertical: true)
            Spacer()
            SettingsButton(title: "Set Up…", tab: .receiver)
            if handover.isOn { Button("Take Turns Instead") { handover.isOn = false }.help("The receiver does its other jobs again. What was heard stays.") }
            else { Button("Hand Over the Receiver") { if model.playing == .live { model.stopPlaying() }; handover.isOn = true }.disabled(!model.canHandOver).help("Receive nothing else until you end it") }
        }
        .padding(.horizontal, 16).padding(.vertical, 8).background(.quaternary.opacity(0.4))
    }
    private var words: String {
        let hz = megahertz(handover.decoder.hz)
        guard model.running else { return "If you run a decoder of your own on this Mac, the app can hand the receiver to it. No receiver is running at the moment." }
        guard model.canHandOver else { return "Your own decoder would listen at \(hz), which this receiver doesn’t reach." }
        guard handover.isOn else { return "If you run a decoder of your own on this Mac, the app can hand it what the receiver hears at \(hz)." }
        let trouble = handover.trouble.map { " It says: \($0)" } ?? ""
        if model.playing == .live { return "The receiver goes back to your decoder when you stop listening live." }
        if model.paused { return "The receiver is paused. Your decoder gets nothing until you let it go on." }
        switch handover.state {
        case .off, .calling: return "Calling your decoder at port \(handover.decoder.port)…"
        case .lost(let why): return "\(why) The app tries again every two seconds."
        case .connected:
            let n = handover.answers.count, heard = handover.answers.last.map { "It has answered \(n == 1 ? "once" : "\(n) times"), last \(ago($0))." + (handover.hasTexts ? " Its texts are under Messages." : "") } ?? "It hasn’t read anything yet."
            return "\(handover.name.map { "“\($0)”" } ?? "Your decoder") gets what is received at \(hz). Meanwhile nothing else is received. \(heard)\(trouble)"
        }
    }
}

private extension String { var onlyFirst: String { prefix(1).uppercased() + dropFirst() } }
