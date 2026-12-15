import SwiftUI

/// Under the toolbar, on every page: how the receiver works now, and where it goes. It scans by itself, goes round the
/// bookmarks like the memory of a scanner, or stays live where somebody tuned it.
struct ControlStrip: View {
    @Environment(AppModel.self) private var model
    @State private var asksToRecord = false

    enum Way: String, CaseIterable, Identifiable {
        case scan = "Scan", bookmarks = "Bookmarks", live = "Live"
        var id: String { rawValue }
        /// Dark enough for white letters, in light windows and dark ones.
        var color: Color { self == .scan ? pair(0x1A7F37, 0x238636) : self == .bookmarks ? pair(0x0A64D8, 0x1F6FEB) : pair(0xD70015, 0xDA3633) }
    }
    /// What it's doing now, outlined and named in this colour.
    static let now = pair(0x1A7F37, 0x3FB950)

    var body: some View {
        if model.running {
            let way = way
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 16) {
                    switcher(way).frame(width: 228)
                    Group {
                        switch way {
                        case .live: LiveTuner()
                        case .bookmarks: MarkChips()
                        case .scan: BandChips()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background { ZStack { Rectangle().fill(.background); if way == .live { Rectangle().fill(Color.red.opacity(0.08)) } } }
                Divider()
            }
            .confirmationDialog("Going round your bookmarks records whoever talks", isPresented: $asksToRecord) {
                Button("Record Conversations and Go Round") { model.chooseRecording(true); model.scanMarks() }
            } message: { Text("You chose to listen without recording. Going round the bookmarks needs recording to be on, for this and from now on, until you switch it off in Settings.") }
        }
    }

    private var way: Way { model.playing == .live ? .live : model.scansMarks ? .bookmarks : .scan }
    private var talkMarks: Int { model.marks.count { model.receiver.covers($0) } }

    /// Three keys, like the ones on a scanner. The one that is on is filled with its colour.
    private func switcher(_ now: Way) -> some View {
        HStack(spacing: 2) {
            ForEach(Way.allCases) { w in
                let on = w == now
                Button { go(w) } label: {
                    Text(w.rawValue).font(.callout.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 4)
                        .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .background(on ? AnyShapeStyle(w.color) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(!on && !can(w))
                .help(help(w))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .contain).accessibilityLabel("How the receiver works")
    }
    private func can(_ w: Way) -> Bool {
        switch w {
        case .scan: true
        case .bookmarks: talkMarks > 0
        case .live: model.canGoBackLive
        }
    }
    private func help(_ w: Way) -> String {
        switch w {
        case .scan: "The receiver takes turns between its jobs by itself"
        case .bookmarks: talkMarks > 0 ? "The receiver goes round your bookmarks where people talk, records whoever does, and receives nothing else"
            : "Bookmark frequencies where people talk, in AM, FM or SSB, and the receiver can go round them alone"
        case .live: model.canGoBackLive ? "Listen live where you last tuned in. Nothing else is received until you go back to scanning"
            : "Click Tune In on a signal to listen to it live"
        }
    }
    private func go(_ w: Way) {
        guard w != way else { return }
        switch w {
        case .scan:
            if model.playing == .live { model.stopPlaying() }
            if model.scansMarks { model.stopScanningMarks() }
        case .bookmarks:
            if model.playing == .live { model.stopPlaying() }
            // Going round them is for recording whoever talks, which the user has to have chosen.
            if model.recordsConversations { model.scanMarks() } else { asksToRecord = true }
        case .live:
            model.goBackLive()
        }
    }
}

/// One place on the dial, or one job, as a key that is lit while it's in the round.
private struct Chip: Identifiable {
    enum State { case on, off, cannot }
    let id: String, name: String, place: String, color: Color, state: State, isNow: Bool, help: String
    /// Only a job's turn has a beginning. Places for voices change within the turn.
    var timed = true
    var flip: (() -> Void)?
}

private struct ChipView: View {
    @Environment(AppModel.self) private var model
    let chip: Chip
    var waits = false

    var body: some View {
        Button { chip.flip?() } label: {
            VStack(alignment: .leading, spacing: 3) {
                Capsule().fill(chip.color.opacity(chip.state == .on ? 1 : 0.3)).frame(height: 3)
                HStack(spacing: 5) {
                    Text(chip.name).font(.callout.weight(.medium)).foregroundStyle(chip.state == .on ? .primary : .secondary)
                    if chip.isNow, !chip.timed {
                        Text("now").font(.caption.weight(.semibold)).foregroundStyle(ControlStrip.now)
                    } else if chip.isNow, let since = model.turns.since {
                        TimelineView(.periodic(from: .now, by: 1)) { t in
                            Text("now, \(max(0, Int(t.date.timeIntervalSince(since)))) s").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(ControlStrip.now)
                        }
                    }
                }
                Text(chip.state == .cannot ? "needs an RTL-SDR" : chip.place).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize()
            .padding(.horizontal, 7).padding(.top, 5).padding(.bottom, 6)
            .background(chip.state == .on ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7).strokeBorder(chip.isNow ? AnyShapeStyle(ControlStrip.now) : AnyShapeStyle(.quaternary), lineWidth: chip.isNow ? 2 : chip.state == .on ? 0 : 1)
            }
            .opacity(waits && !chip.isNow ? 0.5 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(chip.flip == nil)
        .help(chip.help)
        .accessibilityLabel(chip.name)
        .accessibilityValue([chip.place, chip.state == .on ? "in the round" : chip.state == .off ? "left out" : "needs an RTL-SDR", chip.isNow ? "now" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// Where the receiver listens for voices, and its other jobs, each lit while it's in the round.
private struct BandChips: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let focus = model.focus
        VStack(alignment: .leading, spacing: 7) {
            row("Voices") {
                ForEach(places) { ChipView(chip: $0, waits: focus != nil || model.paused) }
            }
            if !model.isOn(.voices) { voicesOff }
            row("Other jobs") {
                ForEach(jobs) { ChipView(chip: $0, waits: focus != nil || model.paused) }
            }
            if model.paused {
                Text("Paused. Resume lets the receiver go on from where it was.").font(.callout).foregroundStyle(.secondary)
            } else if let focus {
                HStack(spacing: 10) {
                    Text("It stays with \(focus.noun) until you press Take Turns. The others wait.").font(.callout).foregroundStyle(.secondary)
                    Button("Take Turns") { model.takeTurns() }.controlSize(.small)
                }
            }
        }
    }

    private func row(_ title: String, @ViewBuilder _ chips: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title).font(.callout).foregroundStyle(.secondary).frame(width: 70, alignment: .leading).padding(.top, 10)
            Flow(spacing: 5) { chips() }
        }
    }

    @ViewBuilder private var voicesOff: some View {
        HStack(spacing: 10) {
            if model.recordsConversations {
                Text("Voices are left out.").font(.callout).foregroundStyle(.secondary)
                Button("Take Turns With Voices") { model.turn(.voices, on: true) }.controlSize(.small)
            } else {
                Text("You chose not to record conversations, so the receiver doesn’t listen for them.").font(.callout).foregroundStyle(.secondary)
                Button("Record Conversations") { model.chooseRecording(true) }.controlSize(.small).help("The receiver records whoever talks in these places. You can switch it off in Settings.")
            }
        }
        .padding(.leading, 78)
    }

    /// The place of the conversation it's listening for now, if any.
    private var placeNow: ChatterPlan.Place? {
        let hz: Double
        switch model.activity {
        case .patrolling(let h), .following(let h, _): hz = h
        default: return nil
        }
        // What it hears is a window around this, so the nearest band with a place counts.
        let near = BandPlan.bands.filter { ChatterPlan.place($0) != nil && $0.range.upperBound > hz - Detector.usable && $0.range.lowerBound < hz + Detector.usable }
        return near.min { distance($0.range, hz) < distance($1.range, hz) }.flatMap(ChatterPlan.place)
    }
    private func distance(_ r: ClosedRange<Double>, _ hz: Double) -> Double { r.contains(hz) ? 0 : min(abs(r.lowerBound - hz), abs(r.upperBound - hz)) }

    private var places: [Chip] {
        let voices = model.isOn(.voices), now = placeNow
        return ChatterPlan.Place.allCases.map { p in
            let heard = BandPlan.bands.contains { ChatterPlan.place($0) == p && model.receiver.covers($0.range.lowerBound) }
            let on = voices && model.plan.places.contains(p)
            let state: Chip.State = !heard ? .cannot : on ? .on : .off
            let flip: (() -> Void)? = voices && heard ? { if model.plan.places.contains(p) { model.plan.places.remove(p) } else { model.plan.places.insert(p) } } : nil
            return Chip(id: p.rawValue, name: p.short, place: p.reach, color: p.color, state: state, isNow: now == p, help: help(p.rawValue, state, voices: voices), timed: false, flip: flip)
        }
    }

    private var jobs: [Chip] {
        let order: [Job] = [.planes, .messages, .sensors, .ships, .sweep, .beacons, .stations, .pictures]
        return order.map { j in
            let can = model.canHear(j), on = can && model.isOn(j)
            let state: Chip.State = !can ? .cannot : on ? .on : .off
            var place = j.reach
            if j == .sweep, let p = model.firstSweep { place = "first look, \(Int(p * 100)) %" }
            return Chip(id: j.rawValue, name: j.short, place: place, color: j.color, state: state, isNow: model.doing == j, help: help(j.rawValue, state, voices: true),
                        flip: can ? { model.turn(j, on: !model.isOn(j)) } : nil)
        }
    }

    private func help(_ name: String, _ state: Chip.State, voices: Bool) -> String {
        switch state {
        case .cannot: "The \(model.receiver.rawValue) can’t receive \(name). This needs an RTL-SDR."
        case .on: "\(name) is in the round. Click to leave it out, so the others come round more often."
        case .off: voices ? "\(name) is left out. Click to take turns with it again." : "Conversations aren’t recorded, so the receiver doesn’t listen here."
        }
    }
}

/// The bookmarks it goes round, with the one it listens at now outlined.
private struct MarkChips: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let marks = model.bookmarks.all.filter { ChatterPlan.talks($0.mode) && model.receiver.covers($0.hz) }.sorted { $0.hz < $1.hz }, now = nowHz
        VStack(alignment: .leading, spacing: 7) {
            Flow(spacing: 5) {
                ForEach(marks) { m in
                    let here = now.map { h in marks.min { abs($0.hz - h) < abs($1.hz - h) }?.id == m.id && abs(m.hz - h) < Detector.usable } ?? false
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.name ?? m.title).font(.callout.weight(.medium))
                        Text(megahertz(m.hz)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .fixedSize()
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(here ? AnyShapeStyle(.blue) : AnyShapeStyle(.clear), lineWidth: 2) }
                    .accessibilityElement(children: .combine).accessibilityValue(here ? "now" : "")
                }
            }
            Text("It stops at whoever talks and records them, then goes on. Planes, ships, sensors and messages wait.").font(.callout).foregroundStyle(.secondary)
        }
    }
    private var nowHz: Double? {
        switch model.activity {
        case .patrolling(let h), .following(let h, _): h
        default: nil
        }
    }
}

/// Where it's tuned while somebody listens live. The frequency can be typed over to go elsewhere.
private struct LiveTuner: View {
    @Environment(AppModel.self) private var model
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        if let s = model.current {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 12) {
                    HStack(spacing: 4) {
                        TextField("MHz", text: $typed).font(.title2.weight(.semibold).monospacedDigit()).textFieldStyle(.plain).lineLimit(1).frame(width: 112)
                            .focused($typing)
                            .onSubmit { tune(s) }
                            .help("Type a frequency in MHz and press Return. The \(model.receiver.rawValue) hears " + model.receiver.coverage.map { String(format: "%g to %g", $0.lowerBound / 1e6, $0.upperBound / 1e6) }.joined(separator: " and ") + " MHz.")
                            .accessibilityLabel("Frequency in MHz")
                        Text("MHz").foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .fixedSize()
                    .background(.background, in: .rect(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(typing ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.red.opacity(0.3))) }
                    tuning(s)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.isByHand || s.title.isEmpty ? "Tuned by hand" : s.title).fontWeight(.semibold).lineLimit(1)
                        if !s.band.isEmpty { Text(s.band).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Meter(snr: model.level.snr, open: model.level.open)
                    Spacer(minLength: 8)
                    Button("Back to Scanning", systemImage: "antenna.radiowaves.left.and.right") { model.stopPlaying() }
                        .buttonStyle(.borderedProminent).help("Stop listening live. The receiver goes on scanning by itself.")
                }
                Text("Nothing else is received while you listen: no planes, ships, voices, messages or sensors. It stays here until you go back to scanning.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .onAppear { typed = mhz(s.hz) }
            .onChange(of: s.hz) { if !typing { typed = mhz(s.hz) } }
            .onChange(of: typing) { if !typing { typed = mhz(model.current?.hz ?? s.hz) } }
        }
    }

    private func mhz(_ hz: Double) -> String { String(format: "%.4f", hz / 1e6) }
    private func tune(_ s: Signal) {
        if let v = Double(typed.replacingOccurrences(of: ",", with: ".")), model.canListen(hz: v * 1e6) { model.listen(hz: v * 1e6); typing = false } else { NSSound.beep() }
    }
    @ViewBuilder private func tuning(_ s: Signal) -> some View {
        Picker("Mode", selection: Binding(get: { s.mode }, set: { model.listen(hz: s.hz, mode: $0) })) { ForEach(Mode.allCases.filter { $0 != .none }, id: \.self) { Text($0.title) } }
            .labelsHidden().fixedSize().help("How it’s heard")
        let step = s.mode == .wfm ? 50_000.0 : s.mode == .usb || s.mode == .lsb || s.mode == .cw ? 50 : 1_000
        ControlGroup {
            Button("Lower", systemImage: "minus") { model.listen(hz: s.hz - step, mode: s.mode) }.help("Tune down \(megahertz(step))")
            Button("Higher", systemImage: "plus") { model.listen(hz: s.hz + step, mode: s.mode) }.help("Tune up \(megahertz(step))")
        }
        .fixedSize()
    }
}

/// How far above the noise what's heard is.
private struct Meter: View {
    let snr: Float, open: Bool
    var body: some View {
        let lit = max(0, min(10, Int((snr / 3).rounded())))
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<10, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(i < lit ? AnyShapeStyle(open ? .green : .secondary) : AnyShapeStyle(.quaternary)).frame(width: 4, height: 6 + CGFloat(i) * 1.4)
            }
            Text("\(max(0, Int(snr.rounded()))) dB").font(.caption).monospacedDigit().foregroundStyle(.secondary).padding(.leading, 4)
        }
        .accessibilityElement().accessibilityLabel("Signal").accessibilityValue("\(max(0, Int(snr.rounded()))) decibels above the noise")
    }
}

private extension ChatterPlan.Place {
    var short: String {
        switch self {
        case .cb: "CB"
        case .shortwave: "HF aircraft"
        case .military: "Military air"
        default: rawValue
        }
    }
    var reach: String {
        switch self {
        case .airband: "118–137 MHz"
        case .ham: "HF, 2 m, 70 cm"
        case .marine: "156–162 MHz"
        case .cb: "27 MHz"
        case .services: "138–174 MHz"
        case .shortwave: "3–18 MHz"
        case .military: "230–260 MHz"
        }
    }
    var color: Color {
        switch self {
        case .airband, .shortwave, .military: Category.aircraft.color
        case .ham: Category.ham.color
        case .marine: Job.ships.color
        case .cb: Category.cb.color
        case .services: Category.other.color
        }
    }
}

private extension Job {
    var short: String {
        switch self {
        case .sweep: "New signals"
        case .beacons: "Beacons"
        case .stations: "Stations"
        case .pictures: "Satellites"
        default: rawValue
        }
    }
    var reach: String {
        switch self {
        case .planes: "1090 MHz"
        case .messages: "FT8, APRS…"
        case .sensors: "315–868 MHz"
        case .ships: "162 MHz"
        case .sweep: "everywhere"
        case .beacons: "and clocks"
        case .stations: "FM and AM"
        case .pictures: "137 MHz"
        case .voices: ""
        }
    }
}
