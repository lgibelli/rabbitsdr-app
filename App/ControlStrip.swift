import SwiftUI

/// The receiver's plan, under the toolbar on every page: how the receiver works now, and where it goes. It scans by itself,
/// goes round the bookmarks like the memory of a scanner, or stays live where somebody tuned it. A click on a job or a place
/// tells what it is, and leaves it out or lets the receiver stay with it.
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
                    VStack(alignment: .leading, spacing: 8) {
                        switcher(way)
                        ReceiverMenu()
                        if !model.turns.isEmpty { TurnBar() }
                    }
                    .frame(width: 228)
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
            .accessibilityElement(children: .contain).accessibilityLabel("The receiver’s plan")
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
    enum Kind { case job(Job), place(ChatterPlan.Place) }
    let kind: Kind, name: String, place: String, color: Color, state: State, isNow: Bool
    var id: String { switch kind { case .job(let j): j.rawValue; case .place(let p): p.rawValue } }
    /// Only a job's turn has a beginning. Places for voices change within the turn.
    var timed: Bool { if case .job = kind { true } else { false } }
}

private struct ChipView: View {
    @Environment(AppModel.self) private var model
    let chip: Chip
    var waits = false
    @State private var opens = false

    var body: some View {
        let on = chip.state == .on
        VStack(alignment: .leading, spacing: 3) {
            // Lit while it's in the round, an empty outline while it's left out.
            Capsule().fill(on ? chip.color : .clear).overlay { if !on { Capsule().strokeBorder(chip.color, lineWidth: 1) } }.frame(height: 3)
            HStack(alignment: .top, spacing: 4) {
                Button { opens.toggle() } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(chip.name).font(.callout.weight(.medium)).strikethrough(chip.state == .cannot)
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
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("\(chip.name): what it is, and whether the receiver takes turns with it")
                .popover(isPresented: $opens, arrowEdge: .bottom) {
                    switch chip.kind {
                    case .job(let j): JobCard(job: j)
                    case .place(let p): PlaceCard(place: p)
                    }
                }
                .accessibilityLabel(chip.name)
                .accessibilityValue([chip.place, on ? "in the round" : chip.state == .off ? "left out" : "needs an RTL-SDR", chip.isNow ? "now" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
                if let flip {
                    Button(action: flip) {
                        Image(systemName: on ? "xmark" : "plus").font(.system(size: 8, weight: .bold))
                            .frame(width: 16, height: 16)
                            .foregroundStyle(on ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                            .background(on ? AnyShapeStyle(.quaternary) : AnyShapeStyle(chip.color), in: .circle)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .help(on ? "Leave \(chip.name) out, so the others come round more often" : "Take turns with \(chip.name) again")
                    .accessibilityLabel(on ? "Leave out \(chip.name)" : "Take turns with \(chip.name)")
                }
            }
        }
        .fixedSize()
        .padding(.horizontal, 6).padding(.top, 5).padding(.bottom, 6)
        .background(on ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
        .overlay {
            if chip.isNow { RoundedRectangle(cornerRadius: 7).strokeBorder(ControlStrip.now, lineWidth: 2) }
            else if !on { RoundedRectangle(cornerRadius: 7).strokeBorder(.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2])) }
        }
        .opacity(waits && !chip.isNow ? 0.5 : 1)
    }

    /// A job can be switched while its receiver can hear it; a place while voices are on.
    private var flip: (() -> Void)? {
        guard chip.state != .cannot else { return nil }
        switch chip.kind {
        case .job(let j): return model.canHear(j) ? { model.turn(j, on: !model.isOn(j)) } : nil
        case .place(let p): return model.isOn(.voices) ? { if model.plan.places.contains(p) { model.plan.places.remove(p) } else { model.plan.places.insert(p) } } : nil
        }
    }
}

/// Where the receiver listens for voices, and its other jobs, each lit while it's in the round.
private struct BandChips: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let focus = model.focus
        VStack(alignment: .leading, spacing: 7) {
            row(VoicesLabel()) {
                ForEach(places) { ChipView(chip: $0, waits: focus != nil || model.paused) }
            }
            if !model.isOn(.voices) { voicesOff }
            row(Text("Other jobs").font(.callout).foregroundStyle(.secondary).padding(.top, 10)) {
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

    private func row(_ title: some View, @ViewBuilder _ chips: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 8) {
            title.frame(width: 64, alignment: .leading)
            Flow(spacing: 4) { chips() }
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
        .padding(.leading, 72)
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
            return Chip(kind: .place(p), name: p.short, place: p.reach, color: p.color, state: state, isNow: now == p)
        }
    }

    private var jobs: [Chip] {
        let order: [Job] = [.planes, .messages, .sensors, .ships, .sweep, .beacons, .stations, .pictures]
        return order.map { j in
            let can = model.canHear(j), on = can && model.isOn(j)
            let state: Chip.State = !can ? .cannot : on ? .on : .off
            var place = j.reach
            if j == .sweep, let p = model.firstSweep { place = "first look, \(Int(p * 100)) %" }
            return Chip(kind: .job(j), name: j.short, place: place, color: j.color, state: state, isNow: model.doing == j)
        }
    }
}

/// "Voices", which opens what there is to choose about them for all the places at once.
private struct VoicesLabel: View {
    @Environment(AppModel.self) private var model
    @State private var opens = false
    var body: some View {
        Button { opens.toggle() } label: {
            HStack(spacing: 3) {
                Text("Voices")
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.callout).foregroundStyle(model.doing == .voices ? AnyShapeStyle(ControlStrip.now) : AnyShapeStyle(.secondary))
            .padding(.top, 10).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Whether conversations are recorded, and how long the receiver stays with one")
        .popover(isPresented: $opens, arrowEdge: .bottom) { VoicesCard() }
    }
}

/// The receiver in use, and the way to stop it.
private struct ReceiverMenu: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        HStack(spacing: 6) {
            Menu {
                Picker("Receiver to Use", selection: $model.preferredReceiver) {
                    Text("Any Receiver").tag(Receiver?.none)
                    ForEach(Receiver.allCases) { Text($0.rawValue).tag(Receiver?.some($0)) }
                }
                .pickerStyle(.inline)
                Divider()
                Button("Stop Receiver") { model.toggleReceiver() }
            } label: {
                Label(model.isDemo ? "Demo receiver" : model.receiver.rawValue, systemImage: "antenna.radiowaves.left.and.right").font(.callout)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Which receiver to use when both are plugged in, or stop it")
            Spacer(minLength: 0)
            InfoButton(about: .plan)
        }
    }
}

/// A job, what it does, and whether the receiver takes turns with it or stays with it.
private struct JobCard: View {
    @Environment(AppModel.self) private var model
    let job: Job

    var body: some View {
        let can = model.canHear(job), on = can && model.isOn(job)
        Card(symbol: job.symbol, color: on ? job.color : .secondary, title: job.rawValue, isNow: model.doing == job,
             isOn: Binding(get: { on }, set: { model.turn(job, on: $0) }), canSwitch: can) {
            Text(text(can, on)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if on, model.running, job.canStay { StayButtons(job: job) }
        }
    }

    private func text(_ can: Bool, _ on: Bool) -> String {
        if !can { return "The \(model.receiver.rawValue) can’t receive this. It needs an RTL-SDR." }
        if !on { return "Left out, so the others have their turn more often." }
        if job == .pictures {
            let pass = model.nextPass.map { $0.rises <= Date() ? "A satellite is passing until \(moment($0.sets))." : "The next satellite passes at \($0.begins)." }
            let map = model.watchesMaps ? WeatherMaps.next(after: Date()).map { "The next weather map comes at \(moment($0))." } : nil
            let all = [pass, map].compactMap(\.self)
            if !all.isEmpty { return job.about + ". " + all.joined(separator: " ") + " Meanwhile nothing else is received." }
        }
        return job.about
    }
}

/// Conversations, for all the places at once.
private struct VoicesCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let on = model.isOn(.voices)
        Card(symbol: Job.voices.symbol, color: on ? Job.voices.color : .secondary, title: "Voices", isNow: model.doing == .voices,
             isOn: Binding(get: { on }, set: { model.turn(.voices, on: $0) }), canSwitch: true) {
            Text(on ? "Records when somebody talks, in the places lit beside Voices. The receiver hears 0.6 MHz at a time: the fewer places, the less it misses."
                 : model.recordsConversations ? "Left out, so the others have their turn more often."
                 : "Conversations aren’t recorded, so the receiver doesn’t listen for them. Switched on, it records them and writes down what is said, all on this Mac, until you switch it off here or in Settings.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if on {
                Divider()
                Toggle("Stay until a conversation is over", isOn: $model.plan.staysUntilOver)
                Text("It waits half a minute or more for an answer on the ham bands, some seconds elsewhere, and records everything, however long it takes. Meanwhile nothing else is received. Switched off, it moves on after a short silence, and after three minutes at the latest.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.running { StayButtons(job: .voices) }
            }
        }
    }
}

/// One place where people talk.
private struct PlaceCard: View {
    @Environment(AppModel.self) private var model
    let place: ChatterPlan.Place

    var body: some View {
        let voices = model.isOn(.voices), heard = BandPlan.bands.contains { ChatterPlan.place($0) == place && model.receiver.covers($0.range.lowerBound) }
        let on = voices && model.plan.places.contains(place)
        Card(symbol: Job.voices.symbol, color: on ? place.color : .secondary, title: place.rawValue, isNow: false,
             isOn: Binding(get: { on }, set: { if $0 { model.plan.places.insert(place) } else { model.plan.places.remove(place) } }), canSwitch: voices && heard) {
            Text(place.reach).font(.callout.weight(.medium))
            Text(place.about).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !heard { Text("The \(model.receiver.rawValue) can’t receive here. It needs an RTL-SDR.").font(.callout).foregroundStyle(.secondary) }
            else if !voices { Text("Voices are off, so the receiver listens nowhere. Switch them on under Voices.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            else if !on { Text("Left out, so the other places come round more often.").font(.callout).foregroundStyle(.secondary) }
        }
    }
}

private struct StayButtons: View {
    @Environment(AppModel.self) private var model
    let job: Job
    var body: some View {
        if model.stay == job {
            HStack(spacing: 10) {
                Text("It stays here. The others wait.").font(.callout).foregroundStyle(.secondary)
                Button("Take Turns") { model.takeTurns() }
            }
        } else {
            Button("Stay Here") { model.stay(with: job) }.help("The receiver does nothing else until you press Take Turns")
        }
    }
}

/// The frame of the cards above.
private struct Card<Content: View>: View {
    let symbol: String, color: Color, title: String, isNow: Bool
    let isOn: Binding<Bool>, canSwitch: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(color).frame(width: 20)
                Text(title).font(.headline)
                if isNow { Text("now").font(.caption.weight(.semibold)).foregroundStyle(ControlStrip.now) }
                Spacer(minLength: 12)
                Toggle(title, isOn: isOn).toggleStyle(.switch).labelsHidden().disabled(!canSwitch)
            }
            content
        }
        .padding(16).frame(width: 320, alignment: .leading)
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
    var about: String {
        switch self {
        case .airband: "Pilots and control towers, in AM. Planes are high up, so they are heard from far away."
        case .ham: "Radio amateurs: on the short waves in SSB, on 2 m and 70 cm in FM, often through repeaters that pass them on."
        case .marine: "Ships, ports and the coast guard, in FM. Channel 16 is for calling and for distress."
        case .cb: "Citizens band: 40 channels anyone may use without a licence, in FM or AM."
        case .services: "Taxis, security, transport and other services that still talk in analogue FM."
        case .shortwave: "Planes over the oceans talk to control centres thousands of kilometres away, in USB on the short waves."
        case .military: "Military planes and bases, in AM."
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
