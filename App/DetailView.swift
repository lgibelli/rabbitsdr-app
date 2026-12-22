import SwiftUI

/// Everything about one signal, always in the same order: its sound, what it says, where it is, what came before, and how it works.
struct DetailView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("explains") private var explains = true
    let signal: Signal

    var body: some View {
        let s = signal, r = model.pickedRecording, about = model.explanation(s)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                header(s, r)
                SoundView(signal: s, recording: r)
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    words(s, r)
                    stations(s)
                    if DecodedView.suits(s, model), !model.isStaged(s) { part("What it says") { DecodedView(signal: s) } }
                    repeater(s, r)
                    part("Where it is on the dial") { BandStrip(signal: s) }
                    earlier(s, r)
                    VStack(alignment: .leading, spacing: 10) {
                        Button { explains.toggle() } label: {
                            HStack(spacing: 6) { Image(systemName: explains ? "chevron.down" : "chevron.right").frame(width: 12); Text("How it works").font(.headline) }.contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityValue(explains ? "Open" : "Closed")
                        if explains {
                            VStack(alignment: .leading, spacing: 2) { Text(about.name).fontWeight(.semibold); Text(about.kind).font(.callout).foregroundStyle(.secondary) }
                            Explanation(about: about)
                        }
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(s.id)       // another signal begins at the top
        }
    }

    private func part(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.headline); content() }
    }

    // MARK: What it is

    private func header(_ s: Signal, _ r: Recording?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(megahertz(s.hz)).font(.title.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled)
                BookmarkButton(signal: s).font(.title3)
                Spacer(minLength: 4)
                if let r { ShareLink(item: model.file(r)) { Label("Share", systemImage: "square.and.arrow.up") }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Share the recording. Many countries forbid passing on conversations that weren’t meant for the public, so check the law where you are.") }
                else if s.loop != nil, !s.isByHand { ShareLink(item: model.loopFile(s)) { Label("Share", systemImage: "square.and.arrow.up") }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Share the recording. Many countries forbid passing on conversations that weren’t meant for the public, so check the law where you are.") }
                Button("Close", systemImage: "xmark") { model.pick(nil) }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Close this column. What plays stops.")
            }
            Text(name(s, r)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) { Text(way(s)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true); InfoButton(about: .reach) }
        }
    }
    private func name(_ s: Signal, _ r: Recording?) -> String {
        let first = r?.note ?? model.bookmarks.at(s)?.name ?? s.station ?? s.title
        var parts = [first]
        for p in [s.title, s.band, s.modeTitle] where !p.isEmpty && !parts.contains(where: { $0.contains(p) }) { parts.append(p) }
        return parts.joined(separator: " · ")
    }
    private func way(_ s: Signal) -> String {
        switch Distance.of(s.hz) {
        case .close: "From close by. Transmitters this small end after a hundred metres or so."
        case .sight: "Waves this short travel straight, so it came in line of sight."
        case .horizon: "Waves this long reach beyond the horizon."
        }
    }

    // MARK: What was said

    @ViewBuilder private func words(_ s: Signal, _ r: Recording?) -> some View {
        if let text = r == nil ? model.words(s) : r?.words?.text, !text.isEmpty {
            part("What was said") {
                Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text("Written down by the Mac, so expect mistakes.").font(.callout).foregroundStyle(.secondary)
            }
        } else if let text = s.text, !text.isEmpty, s.ensemble == nil, !DecodedView.suits(s, model), !isRepeater(s, r) {
            part(s.mode == .wfm ? "What it sends as text" : "What was read") {
                Text(s.mode == .cw ? text : text.onOneLine).font(s.mode == .cw ? .body.monospaced() : .body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        if s.mode == .wfm, let about = s.about, let line = about.line(at: Date()) {
            let urgent = [.alarm, .traffic].contains(about.current(at: Date()))
            Text(line).foregroundStyle(urgent ? .primary : .secondary).fontWeight(urgent ? .semibold : .regular).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Digital radio

    @ViewBuilder private func stations(_ s: Signal) -> some View {
        if s.isDABStation {
            if let playing = s.text, !playing.isEmpty {
                part("What it says is playing") { Text(playing).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }
            part("Its block") {
                let station = s.dabStation, all = s.ensemble?.stations.count ?? 1
                let kind = [station?.plus.map { $0 ? "DAB+" : "the old DAB" }, station?.kbps.map { "\($0) kbit/s" }].compactMap { $0 }.joined(separator: ", ")
                Text("One of \(all) stations on \(s.title)" + (s.ensemble?.name.map { ", which calls itself \($0)" } ?? "") + "." + (kind.isEmpty ? "" : " Sent as \(kind)."))
                    .fixedSize(horizontal: false, vertical: true)
                Text(s.playable
                     ? "A block carries all its stations together on one frequency, 1.5 MHz wide. To play one, the receiver takes in the whole block and picks out this station’s part."
                     : station?.plus == false ? "The old DAB codes its sound differently, and the app can’t play it." : "It isn’t known yet how this station is sent. That is read with the names.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else if s.band == Detector.dabBand {
            part("Its stations") {
                if let e = s.ensemble, !e.stations.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(e.stations) { station in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(station.name ?? "Name not read yet").fontWeight(.semibold).foregroundStyle(station.name == nil ? .secondary : .primary)
                                    Text([station.plus.map { $0 ? "DAB+" : "DAB" }, station.kbps.map { "\($0) kbit/s" }].compactMap { $0 }.joined(separator: ", "))
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                if let playing = station.nowPlaying { Text(playing).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                            }
                        }
                    }
                    Text((s.said.map { "Read at \(clock($0)). " } ?? "") + "What a station says is playing is its own text; not all send one, and the old DAB ones aren’t read. Each station is listed on its own, where Tune In plays it.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(model.receiver == .rtlsdr
                         ? "Not read yet. When the receiver takes its turn at radio stations, it stays with one block for up to 25 seconds and reads the names, every quarter of an hour at most."
                         : "The Airspy HF+ takes in 0.77 MHz at once, too little for a block of 1.5 MHz, so it can’t read the names here. An RTL-SDR can.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: The repeater

    private func isRepeater(_ s: Signal, _ r: Recording?) -> Bool { BandPlan.band(at: s.hz)?.isRepeaters == true || r?.tone != nil || r?.keys != nil || model.channel(of: s).map { $0.isRepeater || $0.digital != nil } == true }
    @ViewBuilder private func repeater(_ s: Signal, _ r: Recording?) -> some View {
        let c = model.channel(of: s), call = c?.call, tone = r?.tone ?? c?.tone, ending = c?.ending, digital = c?.digital
        if isRepeater(s, r), call != nil || tone != nil || r?.keys != nil || ending != nil || digital != nil {
            part(digital.map { $0.repeater == false ? "What the radios sent besides the voice" : "What the repeater sent besides the voice" } ?? "What the repeater itself sent") {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                    if let call {
                        GridRow {
                            Text("Its call sign, in Morse code").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) { Text(call).fontWeight(.semibold).textSelection(.enabled); Text(Morse.written(call)).font(.callout.monospaced()).foregroundStyle(.secondary) }
                        }
                    }
                    if let tone { GridRow { Text("Its low tone (CTCSS)").foregroundStyle(.secondary); Text(String(format: "%.1f Hz all the time, too low to notice", tone)).fixedSize(horizontal: false, vertical: true) } }
                    if let digital {
                        GridRow { Text("Digital voice").foregroundStyle(.secondary); Text(digital.kind.full + (digital.repeater == true ? ", sent by a repeater" : digital.repeater == false ? ", sent from radio to radio" : "")).fixedSize(horizontal: false, vertical: true) }
                        if let colour = digital.colour { GridRow { Text("Colour code").foregroundStyle(.secondary); Text("\(colour), so radios set to another colour ignore it").fixedSize(horizontal: false, vertical: true) } }
                        if let via = digital.via { GridRow { Text("Repeater").foregroundStyle(.secondary); Text(via).fontWeight(.semibold).textSelection(.enabled) } }
                        if let speaker = digital.speaker { GridRow { Text(digital.kind == .dmr ? "Last speaker, as their radio calls them" : "Last speaker").foregroundStyle(.secondary); Text(speaker).fontWeight(.semibold).textSelection(.enabled) } }
                        if let radio = digital.radio { GridRow { Text("Number of their radio").foregroundStyle(.secondary); Text("\(radio)").monospacedDigit().textSelection(.enabled) } }
                        if let group = digital.talkgroup {
                            GridRow { Text("Speaking to").foregroundStyle(.secondary); Text("Talkgroup \(group): every radio set to it hears this, here and on repeaters linked to it").fixedSize(horizontal: false, vertical: true) }
                        } else if let callee = digital.callee {
                            GridRow { Text("Speaking to").foregroundStyle(.secondary); Text("The radio \(callee) alone: a private call").fixedSize(horizontal: false, vertical: true) }
                        }
                        if let slot = digital.slot { GridRow { Text("Turn (time slot)").foregroundStyle(.secondary); Text("\(slot) of 2: two conversations share the frequency, taking turns 30 thousandths of a second long").fixedSize(horizontal: false, vertical: true) } }
                        if let lat = digital.latitude, let lon = digital.longitude {
                            GridRow { Text("Where their radio said it was").foregroundStyle(.secondary); Text(String(format: "%.4f° %@, %.4f° %@", abs(lat), lat >= 0 ? "N" : "S", abs(lon), lon >= 0 ? "E" : "W")).monospacedDigit().textSelection(.enabled) }
                        }
                        if let note = digital.note { GridRow { Text("Their text").foregroundStyle(.secondary); Text(note).textSelection(.enabled) } }
                    }
                    switch ending {
                    case .lingers(let seconds)?: GridRow { Text("How each turn ends").foregroundStyle(.secondary); Text("The carrier stays on \(Channel.seconds(seconds)) after the voice stops, waiting for the next one to answer. A radio would stop at once.").fixedSize(horizontal: false, vertical: true) }
                    case .stops?: GridRow { Text("How each turn ends").foregroundStyle(.secondary); Text("The carrier stops as soon as the voice does, so people here talk radio to radio, without a repeater.").fixedSize(horizontal: false, vertical: true) }
                    case nil: EmptyView()
                    }
                    if let keys = r?.keys { GridRow { Text("Keys pressed on a radio").foregroundStyle(.secondary); Text(keys).monospaced() } }
                }
                if let burst = digital?.burst { DMRBurstView(burst: burst).padding(.top, 6) }
            }
        }
    }

    // MARK: What came before

    @ViewBuilder private func earlier(_ s: Signal, _ r: Recording?) -> some View {
        let all = model.recordings(of: s).filter { $0.kind != .picture && $0.id != r?.id }, usage = model.usage(of: s)
        if !all.isEmpty || usage != nil {
            part("Earlier on this frequency") {
                if let u = usage, let n = u.transmissions, let t = u.airtime {
                    Text("\(n == 1 ? "One transmission" : "\(n) transmissions"), \(length(t)) in all, since \(clock(u.counted ?? u.since)).").font(.callout).foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    ForEach(all.prefix(6)) { e in
                        Button { model.play(e) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: "play.fill").font(.caption).foregroundStyle(e.category.color)
                                Text(clock(e.start)).monospacedDigit().frame(width: 96, alignment: .leading)
                                Text(length(e.seconds)).monospacedDigit().foregroundStyle(.secondary).frame(width: 62, alignment: .leading)
                                Text(e.words?.text ?? "").foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.callout).padding(.vertical, 6).contentShape(.rect)
                        }
                        .buttonStyle(.plain).help(e.words?.text ?? "Play this recording")
                        Divider()
                    }
                }
                if all.count > 6 { EarlierRecordings(signal: s).fixedSize() }
                HStack {
                    if model.plan.blocks(s.hz) { Button("Record Conversations Here Again") { model.unblock(s.hz) } }
                    else if model.usage(of: s) != nil || all.contains(where: { $0.kind == .chatter }) { Button("Never Record Conversations Here") { model.block(s.hz, s.station ?? s.name) } }
                }
                .controlSize(.small)
            }
        }
    }
}

/// The sound of a signal, live or recorded, and what can be done with it.
private struct SoundView: View {
    @Environment(AppModel.self) private var model
    let signal: Signal, recording: Recording?

    // The inspector can show a different signal while audio keeps playing.
    private var playback: AppModel.Playing? {
        guard model.current?.id == signal.id else { return nil }
        if case .recording(let id) = model.playing, id != recording?.id { return nil }
        return model.playing
    }

    var body: some View {
        @Bindable var model = model
        let s = signal, live = playback == .live, plays = playback != nil && !live
        VStack(alignment: .leading, spacing: 10) {
            if live { WaterfallView(signal: s).frame(height: 96) }
            else if plays { LoopView(signal: s).frame(height: 92); if !model.keyed.marks.isEmpty, model.guidance(s) == nil { KeysView(color: s.category.color) } }
            Since(date: s.loop?.recorded ?? s.lastSeen) { Text(state(s)) }.font(.callout).fixedSize(horizontal: false, vertical: true)
            Flow(spacing: 8) {
                if live || plays { Button("Stop", systemImage: "stop.fill") { model.stopPlaying() } }
                if !plays { play(s) }
                if plays, recording != nil {
                    Button("Previous", systemImage: "backward.fill") { model.playNext(-1) }.labelStyle(.iconOnly).help("The recording before this one")
                    Button("Next", systemImage: "forward.fill") { model.playNext() }.labelStyle(.iconOnly).help("The recording after this one")
                }
                if !live, s.playable { Button("Tune In", systemImage: "antenna.radiowaves.left.and.right") { if let r = recording { model.listen(hz: r.hz, mode: r.mode) } else { model.listen(s) } }.disabled(!model.running).help("Go to this frequency and listen live") }
                save(s)
                if live, !s.isDABStation { tuning(s) }
            }
            if live || plays {
                HStack(spacing: 10) {
                    HStack { Image(systemName: "speaker.wave.2"); Slider(value: $model.volumeHere, in: 0...1).frame(minWidth: 70, maxWidth: 180) }.accessibilityLabel("Volume").help("The volume on this frequency. It is remembered.")
                    Menu {
                        Picker("Noise filter on this frequency", selection: $model.filteringHere) { ForEach(VoiceFilter.Use.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline)
                        Picker("Noise to take away", selection: $model.strengthHere) { ForEach(VoiceFilter.Strength.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline).disabled(model.filteringHere == .off)
                        if model.habit != nil { Divider(); Button("Use the General Settings Here") { model.forgetHabit() } }
                    } label: { Label("Noise filter: \(model.isFiltering ? "on" : "off")", systemImage: model.isFiltering ? "person.wave.2.fill" : "person.wave.2") }
                    .fixedSize().help("It cleans up voices. What you choose here is remembered for this frequency.")
                }
            }
        }
    }

    @ViewBuilder private func play(_ s: Signal) -> some View {
        if let r = recording { Button("Play", systemImage: "play.fill") { model.play(r) }.buttonStyle(.borderedProminent) }
        else if let l = s.loop { Button("Play Recording", systemImage: "play.fill") { model.playLoop(s) }.help("The last \(length(l.seconds)) heard, the latest at \(clock(l.recorded))") }
    }
    @ViewBuilder private func save(_ s: Signal) -> some View {
        if let r = recording {
            Button(r.saved ? "Saved" : "Save to Library", systemImage: r.saved ? "books.vertical.fill" : "books.vertical") { model.save(r, !r.saved) }.help(r.saved ? "Remove from the library. It stays \(model.keepDays) more \(model.keepDays == 1 ? "day" : "days"), like a new recording, and is then deleted." : "Keep in the library")
        } else if s.loop != nil, playback != .live {
            let saved = model.savedLoop(s) != nil
            Button(saved ? "Saved" : "Save to Library", systemImage: saved ? "books.vertical.fill" : "books.vertical") { model.saveLoop(s) }.disabled(saved).help("The last minute changes all the time. This keeps it as it is now.")
        }
    }
    @ViewBuilder private func tuning(_ s: Signal) -> some View {
        Picker("Mode", selection: Binding(get: { s.mode }, set: { model.listen(hz: s.hz, mode: $0) })) { ForEach(Mode.allCases.filter { $0 != .none }, id: \.self) { Text($0.title) } }.labelsHidden().fixedSize()
        let step = s.mode == .wfm ? 50_000.0 : s.mode == .usb || s.mode == .lsb || s.mode == .cw ? 50 : 1_000
        Button("Lower", systemImage: "minus") { model.listen(hz: s.hz - step, mode: s.mode) }.labelStyle(.iconOnly).help("Tune down")
        Button("Higher", systemImage: "plus") { model.listen(hz: s.hz + step, mode: s.mode) }.labelStyle(.iconOnly).help("Tune up")
    }

    private func state(_ s: Signal) -> String {
        if playback == .live {
            if !model.level.open, s.mode == .nfm || s.mode == .am { return "Quiet now. You’ll hear the next transmission." }
            if !model.level.open, s.isDABStation { return "Nothing comes through yet. If it stays silent, the block is too weak here: a better antenna helps." }
            return "Live, \(Int(max(0, model.level.snr))) dB above the noise"
        }
        if let r = recording { return "Recorded at \(r.start.formatted(date: Calendar.current.isDateInToday(r.start) ? .omitted : .abbreviated, time: .standard)), \(length(r.seconds)), \(Int(r.snr)) dB above the noise" }
        if let l = s.loop { return "The last \(length(l.seconds)) heard, until \(clock(l.recorded)), \(ago(l.recorded)). \(Int(s.snr)) dB above the noise." }
        if s.isAway { return "Not received lately. The bookmark stays." }
        return "Last heard \(ago(s.lastSeen)), \(Int(s.snr)) dB above the noise. " + (s.isFMRadio ? "FM stations play all day, so they aren’t recorded. Tune In plays it live."
                : s.isDABStation ? (s.playable ? "DAB stations play all day, so they aren’t recorded. Tune In plays it live." : "The app can’t play this one.")
                : s.playable ? "There is no recording of it yet." : s.band == Detector.dabBand ? "Its stations are listed once the receiver has read them." : "It’s too wide for this receiver to play.")
    }
}

/// A piece of the dial with the signal in the middle of its neighbours. A click goes to one of them.
private struct BandStrip: View {
    @Environment(AppModel.self) private var model
    let signal: Signal

    private var range: ClosedRange<Double> {
        let most = signal.hz > 30e6 ? 1.5e6 : 0.25e6, b = BandPlan.band(at: signal.hz)?.range
        guard let b else { return signal.hz - most / 2...signal.hz + most / 2 }
        guard b.upperBound - b.lowerBound > 2 * most else { return b }
        let low = min(max(b.lowerBound, signal.hz - most), b.upperBound - 2 * most)
        return low...low + 2 * most
    }
    var body: some View {
        let range = range, span = range.upperBound - range.lowerBound, here = model.listed(.all).filter { range.contains($0.hz) && $0.id != signal.id }
        GeometryReader { geo in
            Canvas { g, size in
                let low = size.height - 16
                func x(_ hz: Double) -> Double { 8 + (hz - range.lowerBound) / span * (size.width - 16) }
                func y(_ v: Float) -> Double { low - 6 - Double(max(0, min(50, v))) / 50 * (low - 16) }
                g.fill(Path(CGRect(x: 0, y: low, width: size.width, height: 2)), with: .color(signal.category.color.opacity(0.7)))
                let digits = span > 4e5 ? 1 : 2, unit = range.lowerBound < 1e6 ? 1e3 : 1e6
                for k in 0...4 {
                    let hz = range.lowerBound + Double(k) / 4 * span
                    g.draw(Text(hz / unit, format: .number.precision(.fractionLength(unit == 1e3 ? 0 : digits)).grouping(.never)).font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: x(hz), y: size.height - 6), anchor: k == 0 ? .leading : k == 4 ? .trailing : .center)
                }
                for s in here { g.fill(Path(ellipseIn: CGRect(x: x(s.hz) - 3, y: y(s.snr) - 3, width: 6, height: 6)), with: .color(s.category.color.opacity(0.55))) }
                let at = x(signal.hz)
                g.fill(Path(CGRect(x: at - 0.75, y: 0, width: 1.5, height: low)), with: .color(.primary))
                g.fill(Path(ellipseIn: CGRect(x: at - 6, y: y(signal.snr) - 6, width: 12, height: 12)), with: .color(signal.category.color))
            }
            .contentShape(.rect)
            .onTapGesture { p in
                let hz = range.lowerBound + (p.x - 8) / (geo.size.width - 16) * span
                if let s = here.min(by: { abs($0.hz - hz) < abs($1.hz - hz) }), abs(s.hz - hz) / span * geo.size.width < 12 { model.open(s) }
            }
        }
        .frame(height: 66).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
        .help("\(signal.band.isEmpty ? "Between bands" : signal.band), in \(range.lowerBound < 1e6 ? "kHz" : "MHz"). Click another dot to go there.")
        .accessibilityElement().accessibilityLabel("\(megahertz(signal.hz)) among \(here.count) other signals")
    }
}
