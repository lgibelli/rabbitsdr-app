import SwiftUI

/// Under the toolbar on every page: how the receiver works now. It scans by itself, goes round the bookmarks like the memory
/// of a scanner, or stays live where somebody tuned it. What it takes turns between is lit in the sidebar.
struct ControlStrip: View {
    @Environment(AppModel.self) private var model
    @State private var asksToRecord = false
    @State private var width: CGFloat = 1_000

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
            let way = way, below = goesBelow(way)
            VStack(spacing: 0) {
                (below ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9)) : AnyLayout(HStackLayout(alignment: way == .scan ? .center : .top, spacing: 16))) {
                    switcher(way).frame(width: 228)
                    Group {
                        switch way {
                        case .live: LiveTuner(isNarrow: width < 640)
                        case .bookmarks: MarkChips()
                        case .scan: ScanLine()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .background { ZStack { Rectangle().fill(.background); if way == .live { Rectangle().fill(Color.red.opacity(0.08)) } } }
                Divider()
            }
            .accessibilityElement(children: .contain).accessibilityLabel("How the receiver works")
            .confirmationDialog("Going round your bookmarks records whoever talks", isPresented: $asksToRecord) {
                Button("Record Conversations and Go Round") { model.chooseRecording(true); model.scanMarks() }
            } message: { Text("You chose to listen without recording. Going round the bookmarks needs recording to be on, for this and from now on, until you switch it off in Settings.") }
        }
    }

    /// Where the page is narrow, what belongs to the key that is on goes below the keys. While it scans there is little to say,
    /// unless it waits for something: then that, and the way out of it, need the room.
    private func goesBelow(_ way: Way) -> Bool {
        switch way {
        case .live: width < 880
        case .bookmarks: width < 620
        case .scan: width < 620 && (model.paused || model.focus != nil)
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

/// While it scans: the receiver, how the last minutes were shared, and whether it stays with something.
private struct ScanLine: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 12) {
            ReceiverMenu()
            // Where room is short, the bar gives way to what the receiver waits for, and otherwise the words to the bar.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { if !model.turns.isEmpty { bar }; words.layoutPriority(waits ? 1 : 0) }
                if waits { words } else if !model.turns.isEmpty { bar }
                Color.clear.frame(height: 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            InfoButton(about: .plan)
        }
    }
    private var waits: Bool { model.paused || model.focus != nil }
    private var bar: some View { TurnBar().frame(minWidth: 104, idealWidth: 104, maxWidth: 300) }
    private var words: some View {
        Group {
            if model.paused { Text("Paused. Resume lets the receiver go on from where it was.") }
            else if let focus = model.focus {
                HStack(spacing: 10) {
                    Text("It stays with \(focus.noun). The others wait.")
                    Button("Take Turns") { model.takeTurns() }.controlSize(.small).fixedSize()
                }
            } else { Text("It takes turns between what is lit in the sidebar.") }
        }
        .font(.callout).foregroundStyle(.secondary).lineLimit(2)
        .frame(minWidth: 0, idealWidth: waits ? 220 : 170, maxWidth: .infinity, alignment: .leading)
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
    /// On two lines: where it's tuned, and below that what is heard there.
    let isNarrow: Bool
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        if let s = model.current {
            VStack(alignment: .leading, spacing: 6) {
                (isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 12))) {
                    HStack(alignment: .center, spacing: 12) { place(s) }
                    HStack(alignment: .center, spacing: 12) { heard(s) }
                }
                Text("Nothing else is received while you listen: no planes, ships, voices, messages or sensors. It stays here until you go back to scanning" + (model.longLive == .stay || model.staysLiveToday ? "." : model.longLive == .goBack ? ", or for five minutes at most." : ", or asks after five minutes."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .onAppear { typed = mhz(s.hz) }
            .onChange(of: s.hz) { if !typing { typed = mhz(s.hz) } }
            .onChange(of: typing) { if !typing { typed = mhz(model.current?.hz ?? s.hz) } }
        }
    }

    /// Where it's tuned, to be typed over, and how it's heard.
    @ViewBuilder private func place(_ s: Signal) -> some View {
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
        // A station of a DAB block is not tuned to: the whole block comes in, and the station is picked from it.
        if !s.isDABStation { tuning(s) }
    }
    /// What is there, how strong it is, and the way back.
    @ViewBuilder private func heard(_ s: Signal) -> some View {
        // Where room is short, the name gives way first. The meter and the way back keep their size.
        VStack(alignment: .leading, spacing: 1) {
            if s.isDABStation {
                Text(s.station ?? "A DAB station").fontWeight(.semibold).lineLimit(1)
                Text(s.text ?? [s.title, s.ensemble?.name].compactMap { $0 }.joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text(s.isByHand || s.title.isEmpty ? "Tuned by hand" : s.title).fontWeight(.semibold).lineLimit(1)
                if !s.band.isEmpty { Text(s.band).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .frame(minWidth: 40, alignment: .leading).layoutPriority(-1)
        Meter(snr: model.level.snr, open: model.level.open).fixedSize()
        Spacer(minLength: 8)
        ViewThatFits(in: .horizontal) {
            back.labelStyle(.titleAndIcon)
            back.labelStyle(.iconOnly)
        }
    }
    private var back: some View {
        Button("Back to Scanning", systemImage: "antenna.radiowaves.left.and.right") { model.stopPlaying() }
            .buttonStyle(.borderedProminent).fixedSize().help("Stop listening live. The receiver goes on scanning by itself.")
    }
    private func mhz(_ hz: Double) -> String { String(format: "%.4f", hz / 1e6) }
    private func tune(_ s: Signal) {
        if let v = Double(typed.replacingOccurrences(of: ",", with: ".")), model.canListen(hz: v * 1e6) { model.listen(hz: v * 1e6); typing = false } else { NSSound.beep() }
    }
    @ViewBuilder private func tuning(_ s: Signal) -> some View {
        Picker("Mode", selection: Binding(get: { s.mode }, set: { model.listen(hz: s.hz, mode: $0) })) { ForEach(Mode.allCases.filter { $0 != .none }, id: \.self) { Text($0.title) } }
            .labelsHidden().frame(width: 118).help("How it’s heard")      // not as wide as its longest choice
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
            // One line, in a space that fits "30 dB": as the number changes, the row must keep its size, or the whole page jumps.
            Text("\(max(0, Int(snr.rounded()))) dB").font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
                .frame(minWidth: 36, alignment: .leading).padding(.leading, 4)
        }
        .accessibilityElement().accessibilityLabel("Signal").accessibilityValue("\(max(0, Int(snr.rounded()))) decibels above the noise")
    }
}
