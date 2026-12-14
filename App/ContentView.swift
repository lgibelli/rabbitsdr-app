import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var frequency = ""

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.page) {
                Label("Diary", systemImage: "book.pages").tag(AppModel.Page.diary)
                row(nil, "Everything", "dot.radiowaves.left.and.right")
                Section("Kinds of signal") { ForEach(Category.allCases) { row($0, $0.title, $0.symbol) } }
                Section("Recordings") {
                    Label("Chatter", systemImage: "bubble.left.and.bubble.right").badge(model.chatter.count { !$0.heard }).tag(AppModel.Page.chatter)
                    Label("All recordings", systemImage: "waveform").tag(AppModel.Page.recordings)
                    Label("Library", systemImage: "books.vertical").badge(model.library.count { !$0.heard }).tag(AppModel.Page.library)
                }
                Section("Discover") {
                    Label("Planes and Ships", systemImage: "airplane.departure").badge(model.crafts.count).tag(AppModel.Page.crafts)
                    Label("Famous signals", systemImage: "star").tag(AppModel.Page.famous)
                    Label("Messages", systemImage: "text.bubble").badge(model.messages.count).tag(AppModel.Page.messages)
                    Label("Sensors", systemImage: "thermometer.medium").badge(model.sensors.count + model.cars.count).tag(AppModel.Page.sensors)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            VStack(spacing: 0) {
                if model.isDemo { DemoBar() }
                if !model.running, !model.signals.isEmpty { notice(offReason, "Start") { model.start() } }
                page
                if let s = model.current {
                    if DecodedPanel.suits(s, model) { Divider(); DecodedPanel() }
                    Divider()
                    PlayerView()
                }
            }
            // Should a page ever need more than there is, the rest of the window stays where it is.
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .navigationTitle(model.isDemo ? "SDRSpy Demo" : "SDRSpy")
            .navigationSubtitle(status)
            .toolbar {
                ToolbarItem {
                    TextField("Tune to MHz", text: $frequency).frame(width: 110).textFieldStyle(.roundedBorder)
                        .onSubmit {
                            if let mhz = Double(frequency.replacingOccurrences(of: ",", with: ".")) { model.listen(hz: mhz * 1e6); frequency = "" }
                        }
                        .help("Type a frequency between 0.009 and 31 or 60 and 260 MHz and press Return")
                }
                ToolbarItem {
                    Button(model.running ? "Stop Receiver" : "Start Receiver", systemImage: model.running ? "stop.fill" : "play.fill") { model.toggleReceiver() }
                        .help(model.running ? "Stop the receiver" : "Start the receiver")
                }
            }
            .searchable(text: $model.query, prompt: "Name, band or frequency")
        }
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .chatter, .recordings, .library: RecordingsView(page: model.page!)
        case .famous: FamousView()
        case .diary where model.running || !model.diary.isEmpty: DiaryView()
        case _ where !model.running && model.signals.isEmpty: welcome
        case .messages: MessagesPage()
        case .sensors: SensorsView()
        case .crafts: CraftsView()
        case .signals(.digital):
            MapView().padding([.horizontal, .top], 16)
            DigitalOnly().padding(.horizontal, 16)
            // Here the content matters more than the signals that carry it. While one of them plays, its own display says the same.
            if model.playing == .live, let s = model.current, DecodedPanel.suits(s, model) { SignalList() } else {
                SignalList().frame(minHeight: 90, maxHeight: 200)
                Divider()
                MessagesView(messages: model.messages).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .signals(.beacon): BeaconPage()
        case .signals(.satellite): SatellitePage()
        case .signals(.image): ImagesPage()
        default:
            if model.page == .signals(.aircraft) { PlanesOffer() }
            MapView().padding([.horizontal, .top], 16)
            SignalList()
        }
    }

    private func row(_ c: Category?, _ title: String, _ symbol: String) -> some View {
        Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(c?.color ?? .primary) }
            .badge(c == .image ? model.images.count : model.count(c)).tag(AppModel.Page.signals(c))
    }

    private var status: String {
        switch model.activity {
        case .sweeping(let hz):
            if let p = model.firstSweep { return "First look around: \(Int(p * 100)) %, at \(String(format: "%.1f", hz / 1e6)) MHz" }
            return "Looking for new signals at \(String(format: "%.1f", hz / 1e6)) MHz"
        case .recording(let hz, let n): return "Recording \(n) \(n == 1 ? "signal" : "signals") near \(String(format: "%.1f", hz / 1e6)) MHz"
        case .patrolling(let hz): return "Listening for voices at \(String(format: "%.1f", hz / 1e6)) MHz"
        case .following(let hz, let n): return "Recording \(n == 1 ? "a conversation" : "\(n) conversations") near \(String(format: "%.1f", hz / 1e6)) MHz"
        case .decoding(let hz, let what): return "Reading \(what) at \(String(format: "%.1f", hz / 1e6)) MHz"
        case .listening: return "Exploring waits while you listen live"
        case .sensors: return "Listening for thermometers and tyres at 433.92 MHz"
        case .crafts(let t): return t == .planes ? "Listening for planes at 1090 MHz" : "Listening for ships at 162 MHz"
        case .turn(let t): return t == .sensors ? "Listening for thermometers and tyres at 433.92 MHz" : t == .planes ? "Listening for planes at 1090 MHz" : "Listening for ships at 162 MHz"
        case .idle: return "Waiting for the next turn"
        case .paused: return "Paused"
        case .stopped: return "Receiver is off"
        }
    }

    private var offReason: String {
        if case .stopped(let why) = model.activity, !why.isEmpty { return why }
        return "The receiver is off. Recordings still play."
    }

    private func notice(_ text: String, _ button: String, action: @escaping () -> Void) -> some View {
        HStack { Image(systemName: "info.circle"); Text(text); Spacer(); Button(button, action: action) }
            .padding(.horizontal, 16).padding(.vertical, 8).background(.yellow.opacity(0.25))
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label("Plug in your Airspy HF+ or RTL-SDR", systemImage: "antenna.radiowaves.left.and.right")
        } description: {
            if case .stopped(let why) = model.activity, !why.isEmpty { Text(why) }
            Text("It starts by itself and needs about two minutes to look at everything it can receive.")
        } actions: { Button("Try the demo") { model.start(demo: true) } }
    }
}

/// Nobody should take an invented weather map for a real one.
struct DemoBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "theatermasks.fill")
            Text("Demo: everything here is invented. Nothing comes from an antenna.").fontWeight(.semibold)
            Spacer()
            Button("Use My Receiver") { model.start() }
        }
        .foregroundStyle(.black).padding(.horizontal, 16).padding(.vertical, 10).background(.orange)
    }
}

/// Whoever looks for planes looks under Aircraft first.
private struct PlanesOffer: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "airplane.departure").foregroundStyle(Category.aircraft.color)
            Text(model.canWatch(.planes) ? "Planes also send their name, height and place." : "Planes also send their name, height and place. That needs an RTL-SDR.")
            Spacer()
            Button("Show Planes on a Map") { UserDefaults.standard.set(Craft.Traffic.planes.rawValue, forKey: "traffic"); model.page = .crafts }.disabled(!model.canWatch(.planes))
        }
        .padding(.horizontal, 16).padding(.top, 12)
    }
}

/// Says what the receiver leaves out while messages are on show.
struct DigitalOnly: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if model.missesConversations {
            Text("While this page is open, the receiver visits only digital frequencies, apart from passing weather satellites, and records no conversations.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The map: the receiver's range in two or three parts, with every known signal at its frequency.
struct MapView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 10) {
            StripView(strip: model.hf, marks: [5, 10, 15, 20, 25, 30])
            StripView(strip: model.vhf, marks: (model.uhf == nil ? [] : [60]) + [80, 100, 120, 140, 160, 180, 200, 220, 240, 260])
            if let uhf = model.uhf { StripView(strip: uhf, marks: [432, 434, 436, 438, 440, 442, 444, 446, 448, 450]) }
        }
        .frame(minHeight: 110, maxHeight: model.uhf == nil ? 210 : 300)
    }
}

private struct StripView: View {
    @Environment(AppModel.self) private var model
    let strip: Strip
    let marks: [Double]
    @State private var hover: CGPoint?

    private var here: [Signal] {
        model.listed.filter { strip.range.contains($0.hz) && model.belongs($0, on: model.category) }
    }
    private func position(_ s: Signal, _ size: CGSize) -> CGPoint {
        CGPoint(x: strip.fraction(s.hz) * size.width, y: height(s.snr, size))
    }
    private func height(_ level: Float, _ size: CGSize) -> Double {
        let bottom = size.height - 20
        return bottom - Double(max(0, min(60, level))) / 60 * (bottom - 8)
    }
    private func nearest(_ p: CGPoint, _ size: CGSize) -> Signal? {
        here.map { ($0, hypot(position($0, size).x - p.x, (position($0, size).y - p.y) * 0.5)) }.filter { $0.1 < 18 }.min { $0.1 < $1.1 }?.0
    }
    private var receiver: Double? {
        switch model.activity {
        case .sweeping(let hz), .recording(let hz, _), .listening(let hz), .patrolling(let hz), .following(let hz, _), .decoding(let hz, _): strip.range.contains(hz) ? hz : nil
        default: nil
        }
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size, found = hover.flatMap { nearest($0, size) }
            Canvas { g, size in draw(&g, size, found) }
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 8))
                .clipShape(.rect(cornerRadius: 8))
                .contentShape(.rect)
                .onContinuousHover { if case .active(let p) = $0 { hover = p } else { hover = nil } }
                .onTapGesture { p in if let s = nearest(p, size) { model.listen(s) } }
                .overlay(alignment: .topLeading) {
                    if let s = found {
                        let p = position(s, size)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(megahertz(s.hz)).fontWeight(.semibold)
                            Text("\(s.station ?? s.title), \(Int(s.snr)) dB").foregroundStyle(.secondary)
                        }
                        .font(.callout).padding(6).background(.regularMaterial, in: .rect(cornerRadius: 6)).fixedSize()
                        .offset(x: p.x > size.width - 220 ? p.x - 210 : p.x + 12, y: min(p.y, size.height - 62)).allowsHitTesting(false)
                    }
                }
        }
        .accessibilityElement()
        .accessibilityLabel("Map of \(here.count) signals from \(Int(strip.range.lowerBound / 1e6)) to \(Int(strip.range.upperBound / 1e6)) megahertz. The list below has the same signals.")
    }

    private func draw(_ g: inout GraphicsContext, _ size: CGSize, _ found: Signal?) {
        let bottom = size.height - 20
        for b in BandPlan.bands where strip.range.contains(b.range.lowerBound) {
            let x = strip.fraction(b.range.lowerBound) * size.width, w = max(1, strip.fraction(b.range.upperBound) * size.width - x)
            let on = model.category == nil || model.category == b.category
            g.fill(Path(CGRect(x: x, y: 0, width: w, height: bottom)), with: .color(b.category.color.opacity(on ? 0.09 : 0.02)))
            g.fill(Path(CGRect(x: x, y: bottom, width: w, height: 3)), with: .color(b.category.color.opacity(on ? 0.9 : 0.2)))
        }
        for m in marks {
            let x = strip.fraction(m * 1e6) * size.width
            g.draw(Text(m == marks.last ? "\(Int(m)) MHz" : "\(Int(m))").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: x, y: size.height - 8),
                   anchor: x > size.width - 30 ? .trailing : .center)
        }
        var area = Path()
        area.move(to: CGPoint(x: 0, y: bottom))
        for (i, v) in strip.levels.enumerated() { area.addLine(to: CGPoint(x: (Double(i) + 0.5) / Double(Strip.columns) * size.width, y: height(v, size))) }
        area.addLine(to: CGPoint(x: size.width, y: bottom))
        g.fill(area, with: .color(.primary.opacity(0.16)))
        if let hz = receiver {
            let x = strip.fraction(hz) * size.width
            g.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: bottom)), with: .color(.primary.opacity(0.7)))
        }
        for s in here {
            let p = position(s, size), big = s.id == found?.id || s.id == model.current?.id
            let r = big ? 6.0 : 4.0, old = Date().timeIntervalSince(s.lastSeen) > 1_800
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            g.stroke(dot, with: .color(Color(nsColor: .textBackgroundColor)), lineWidth: 3)
            g.fill(dot, with: .color(s.category.color.opacity(old || s.bare ? 0.4 : 1)))
        }
    }
}

struct SignalList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let shown = model.shown, marked = model.bookmarked, others = marked.isEmpty ? shown : shown.filter { model.bookmarks.at($0) == nil }
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack { counts(shown.count); Spacer(minLength: 24); controls }
                VStack(spacing: 6) { HStack { counts(shown.count); Spacer() }; HStack { Spacer(); controls } }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            if shown.isEmpty, marked.isEmpty {
                Group {
                    if model.weaker > 0 {
                        ContentUnavailableView {
                            Label("Nothing this strong", systemImage: "waveform.slash")
                        } description: { Text(model.weaker == 1 ? "One weaker signal is hidden." : "\(model.weaker) weaker signals are hidden.") }
                        actions: { Button("Show Any Strength") { model.strengths[model.category] = Strengths.any } }
                    } else if model.category == .satellite, model.firstSweep == nil {
                        ContentUnavailableView("No satellite above you right now", systemImage: "cloud.sun.rain",
                                               description: Text(model.watchesSatellites ? "Weather satellites pass a few times a day, for about ten minutes. The app watches for them and keeps their pictures here."
                                                                                         : "Receiving weather pictures is switched off in Settings."))
                    } else {
                        ContentUnavailableView(model.firstSweep == nil ? "Nothing here right now" : "Still looking", systemImage: "waveform.slash",
                                               description: Text(model.firstSweep == nil ? "Many signals come and go. The receiver keeps checking." : "Signals appear here as they are found."))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !marked.isEmpty { Section("Bookmarks") { rows(marked) } }
                    if marked.isEmpty { rows(others) } else if !others.isEmpty { Section("Other signals") { rows(others) } }
                }
                .listStyle(.plain).scrollContentBackground(.hidden).id(model.asked)
            }
        }
    }

    private func rows(_ list: [Signal]) -> some View { ForEach(list) { SignalRow(signal: $0).listRowInsets(.init(top: 0, leading: 8, bottom: 0, trailing: 8)) } }

    @ViewBuilder private func counts(_ n: Int) -> some View {
        let more = model.unlisted
        Text(n == 1 ? "1 signal" : "\(n) signals").foregroundStyle(.secondary)
        if more > 0 {
            Text(model.showsAll ? "\(more) of them with nothing to hear or read" : "\(more) more with nothing to hear or read").foregroundStyle(.secondary)
                .help("Somebody transmitted, or something nearby caused interference, but it was gone before it could be recorded.")
            Button(model.showsAll ? "Hide" : "Show") { model.showsAll.toggle() }.buttonStyle(.link)
        }
        if let n = model.waiting { Waiting(new: n).padding(.leading, 12) }
    }

    @ViewBuilder private var controls: some View {
        @Bindable var model = model
        let least = model.strengths[model.category], weaker = model.weaker
        HStack(spacing: 8) {
            Text(least == Strengths.any ? "Any strength" : "At least \(least) dB" + (weaker > 0 ? ", \(weaker) hidden" : "")).monospacedDigit()
            Slider(value: Binding(get: { Double(least) }, set: { model.strengths[model.category] = Int($0.rounded()) }), in: Double(Strengths.any)...Double(Strengths.most)) { Text("Least strength") }
                .labelsHidden().frame(width: 110)
        }
        .help("Hides weaker signals on this page and its map. What the app has read, such as a station’s name, always stays. Everything is still received and recorded.")
        Picker("Sort by", selection: $model.sort) { ForEach(AppModel.Sort.allCases, id: \.self) { Text($0.rawValue) } }.fixedSize()
    }
}

/// Brings in what has arrived since a line was clicked.
struct Waiting: View {
    @Environment(AppModel.self) private var model
    let new: Int
    var body: some View {
        Button(new > 0 ? "Show \(new) New" : "Sort Again") { model.showNew() }.buttonStyle(.link).fixedSize()
            .help("Since you clicked a line, the list stays as it is, so that the line doesn’t move away. This brings it up to date.")
    }
}

struct SignalRow: View {
    @Environment(AppModel.self) private var model
    let signal: Signal
    @State private var over = false
    @State private var editsName = false
    @State private var name = ""
    /// It says its name, but nobody knows where it stands.
    private var isLost: Bool { signal.category == .beacon && signal.mode == .am && signal.station.map { AircraftBeacons.shared.find($0, hz: signal.hz).isEmpty } == true }

    var body: some View {
        let s = signal, mark = model.bookmarks.at(s), active = model.current?.id == s.id || s.isAway && model.current.map { $0.isByHand && $0.hz == s.hz && $0.mode == s.mode } == true, live = active && model.playing == .live, replays = active && model.playing == .loop
        HStack(spacing: 12) {
            Button { model.open(s) } label: {
                HStack(spacing: 12) {
                    Image(systemName: live ? "speaker.wave.2.fill" : replays ? "stop.fill" : over && s.loop != nil ? "play.fill" : s.category.symbol)
                        .foregroundStyle(s.category.color).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(megahertz(s.hz)).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1)
                        Text((mark?.name.map { "\($0), " } ?? "") + (model.isAirport(s) ? "\(s.title), airport information" : s.station.map { s.mode == .wfm ? $0 : s.name.components(separatedBy: ", ").contains($0) ? s.name : "\(s.name), identifies as \($0)" + (isLost ? ", place unknown" : "") } ?? (s.own == true ? s.title : s.bare ? "\(s.title): carrier only, probably interference" : s.playable ? (s.mode == .wfm ? s.name : "\(s.title), \(s.mode.title)") : "\(s.title), too wide for this receiver to play")))
                            .font(.callout).foregroundStyle(s.station != nil && s.mode == .wfm ? .primary : .secondary).lineLimit(1)
                            .help(isLost ? "\(s.station!) isn’t in OurAirports’ list of aircraft beacons on this frequency, so it can’t be put on the map. It may be new, or have a new name." : "")
                    }
                    .layoutPriority(1)
                    if let text = s.text {
                        // The time on the right says when something was on the air last, which may be long after the last text.
                        let old = s.said.flatMap { s.lastSeen.timeIntervalSince($0) > 120 ? "At \(clock($0)): " : nil }
                        (Text(old ?? "").font(.callout) + Text(text.onOneLine).font(s.mode == .cw ? .callout.monospaced() : .callout)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(s.mode == .cw && old == nil ? .head : .tail).frame(minWidth: 70, alignment: .leading).padding(.leading, 12)
                            .help(old == nil ? text : "Received \(clock(s.said!)). Since then something was on the air here, but nothing could be read.\n\n\(text)")
                    } else if let words = model.words(s) {
                        Text(words).font(.callout).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                            .frame(minWidth: 70, alignment: .leading).padding(.leading, 12).help("\(words)\n\nWritten down by the Mac, so expect mistakes.")
                    }
                    Spacer(minLength: 8)
                    if s.isAway { Text("Not received lately").foregroundStyle(.secondary).help("The bookmark stays. As soon as something is received here, it appears again.") } else {
                        Text("\(Int(s.snr)) dB").monospacedDigit().frame(width: 52, alignment: .trailing).help("Strength above the noise")
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(ago(s.lastSeen)).foregroundStyle(.secondary).help("Last on the air \(s.lastSeen.formatted(date: .abbreviated, time: .standard))")
                            if let u = model.usage(of: s), let n = u.transmissions, let t = u.airtime {
                                Text("\(n)×, \(length(t))").font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                                    .help("\(n == 1 ? "One transmission" : "\(n) transmissions") received here, \(length(t)) in all, since \(clock(u.counted ?? u.since)). The Chatter page compares all frequencies.")
                            }
                        }
                        .frame(width: 98, alignment: .trailing)
                        recording(s).frame(width: 104, alignment: .trailing)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(!model.canOpen(s))
            .accessibilityLabel("\(s.loop.map { "\(replays ? "Stop" : "Play") \(length($0.seconds)) recorded of" } ?? "Tune in to") \(megahertz(s.hz)), \(mark?.name ?? s.station ?? s.name), " + (s.isAway ? "not received lately" : "\(Int(s.snr)) dB, heard \(ago(s.lastSeen))"))
            .help(s.loop.map { "Play the last \(length($0.seconds)) heard. They may come from several visits, the latest at \(clock($0.recorded))." }
                  ?? (s.playable ? "Nothing recorded here, so a click tunes in" : "DAB blocks are 1.5 MHz wide; this receiver hears 0.77 MHz at once"))
            Group {
                if live { Button("Stop", systemImage: "stop.fill") { model.stopPlaying() }.help("Stop listening here") }
                else if s.playable { Button("Tune In", systemImage: "antenna.radiowaves.left.and.right") { model.listen(s) }.disabled(!model.running).help("Go to this frequency and listen live") }
            }
            .buttonStyle(.bordered).fixedSize().frame(width: 92, alignment: .trailing)
            BookmarkButton(signal: s).font(.title3)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 48 }
        .background(active ? AnyShapeStyle(s.category.color.opacity(0.16)) : over ? AnyShapeStyle(.primary.opacity(0.05)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .opacity(Date().timeIntervalSince(s.lastSeen) > 1_800 ? 0.6 : 1)
        .onHover { over = $0 }
        .contextMenu {
            Button(mark == nil ? "Bookmark" : "Remove Bookmark") { model.bookmark(s, mark == nil) }
            Button(mark?.name == nil ? "Bookmark with a Name…" : "Rename…") { name = mark?.name ?? ""; editsName = true }
            EarlierRecordings(signal: s)
            if model.plan.blocks(s.hz) { Button("Record Conversations Here Again") { model.unblock(s.hz) } } else { Button("Never Record Conversations Here") { model.block(s.hz, s.station ?? s.name) } }
        }
        .alert("Name of the bookmark", isPresented: $editsName) {
            TextField("Who or what is it?", text: $name)
            Button("Save") { model.rename(s, name) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("\(megahertz(s.hz)) is listed first, under this name.") }
    }

    /// What there is to play, and from when.
    private func recording(_ s: Signal) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            if let loop = s.loop {
                Label(length(loop.seconds), systemImage: "play.fill").labelStyle(.titleAndIcon).monospacedDigit()
                Text(clock(loop.recorded)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else if s.playable, !s.bare, !s.category.isData, s.mode != .lrpt {
                // Finding a signal takes a fifth of a second, recording it a visit of its own.
                let gone = Date().timeIntervalSince(s.lastSeen) > 1_800
                Text(gone ? "Not recorded" : "No recording yet").font(.caption).foregroundStyle(.tertiary)
                    .help(gone ? "It was seen while searching, but was gone before the receiver came back to record it." : "It was seen while searching. The receiver will come back to record it, strong signals first.")
            }
        }
    }
}

/// Keeps a frequency at the top of its page.
private struct BookmarkButton: View {
    @Environment(AppModel.self) private var model
    let signal: Signal
    var body: some View {
        let on = model.bookmarks.at(signal) != nil
        Button(on ? "Remove Bookmark" : "Bookmark", systemImage: on ? "bookmark.fill" : "bookmark") { model.bookmark(signal, !on) }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .help(on ? "Remove the bookmark" : "Bookmark this frequency. It’s then listed first and in the library, also while nothing is received there.")
    }
}

/// Everything else recorded on the frequency, as a menu.
private struct EarlierRecordings: View {
    @Environment(AppModel.self) private var model
    let signal: Signal
    var isSmall = false
    var body: some View {
        let list = model.recordings(of: signal).filter { $0.kind != .picture }.prefix(20)
        if !list.isEmpty {
            Menu {
                ForEach(list) { r in
                    Button("\(r.start.formatted(date: Calendar.current.isDateInToday(r.start) ? .omitted : .abbreviated, time: .standard)), \(length(r.seconds))") { model.play(r) }
                }
            } label: { if isSmall { Image(systemName: "clock.arrow.circlepath").accessibilityLabel("Earlier Recordings") } else { Text("Earlier Recordings") } }
            .help("Earlier recordings on this frequency")
        }
    }
}

func ago(_ d: Date) -> String {
    let s = Int(Date().timeIntervalSince(d))
    return s < 5 ? "now" : s < 60 ? "\(s) s ago" : s < 3_600 ? "\(s / 60) min ago" : s < 86_400 ? "\(s / 3_600) h ago" : "\(s / 86_400) d ago"
}

/// The time of day, with the date unless it was today.
func clock(_ d: Date) -> String {
    d.formatted(Calendar.current.isDateInToday(d) ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated).hour().minute())
}

struct PlayerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        if let s = model.current {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) { Text(megahertz(s.hz)).font(.largeTitle.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7); BookmarkButton(signal: s).font(.title2) }
                    HStack(spacing: 6) {
                        Text(model.bookmarks.at(s)?.name ?? s.station ?? s.title).foregroundStyle(.secondary).lineLimit(1)
                        if !DecodedPanel.suits(s, model) { InfoButton(about: model.explanation(s)) }
                    }
                    Text(state(s)).font(.callout).lineLimit(1)
                    if model.playing == .live {
                        HStack {
                            Picker("Mode", selection: Binding(get: { s.mode }, set: { model.listen(hz: s.hz, mode: $0) })) {
                                ForEach(Mode.allCases.filter { $0 != .none }, id: \.self) { Text($0.title) }
                            }
                            .labelsHidden().fixedSize()
                            let step = s.mode == .wfm ? 50_000.0 : s.mode == .usb || s.mode == .lsb || s.mode == .cw ? 50 : 1_000
                            Button("Lower", systemImage: "minus") { model.listen(hz: s.hz - step, mode: s.mode) }.help("Tune down")
                            Button("Higher", systemImage: "plus") { model.listen(hz: s.hz + step, mode: s.mode) }.help("Tune up")
                        }
                        .labelStyle(.iconOnly)
                    }
                }
                .frame(minWidth: 230, maxWidth: 270, alignment: .leading)
                VStack(spacing: 8) {
                    if model.playing == .live { WaterfallView(signal: s) } else { LoopView(signal: s); if !model.keyed.marks.isEmpty, model.guidance(s) == nil { KeysView(color: s.category.color) } }
                    if let words = model.playing == .loop ? model.words(s) : model.playingRecording?.words?.text, !words.isEmpty {
                        Text(words).lineLimit(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).help("Written down by the Mac, so expect mistakes.")
                    } else if let text = s.text, model.playing == .live ? model.guidance(s) == nil && !DecodedPanel.isTyped(s) && (s.mode != .cw || BandPlan.landmark(near: s.hz).map({ $0.teletype == nil }) == true) : !DecodedPanel.suits(s, model) {     // where it has its own place above, it isn't repeated
                        Text(text.onOneLine).font(s.mode == .cw ? .body.monospaced() : .body).lineLimit(1).truncationMode(s.mode == .cw ? .head : .tail)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if s.mode == .wfm, let about = s.about, let line = about.line(at: Date()) {
                        let urgent = [.alarm, .traffic].contains(about.current(at: Date()))
                        Text(line).font(.callout).foregroundStyle(urgent ? .primary : .secondary).fontWeight(urgent ? .semibold : .regular).lineLimit(2).help(line)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                VStack(alignment: .trailing, spacing: 10) {
                    if let r = model.playingRecording {
                        HStack {
                            Button("Previous", systemImage: "backward.fill") { model.playNext(-1) }.help("The recording before this one")
                            Button("Next", systemImage: "forward.fill") { model.playNext() }.help("The recording after this one")
                            Button(r.saved ? "Saved" : "Save", systemImage: r.saved ? "books.vertical.fill" : "books.vertical") { model.save(r, !r.saved) }.help(r.saved ? "Remove from the library" : "Keep in the library")
                            Button("Tune In", systemImage: "antenna.radiowaves.left.and.right") { model.listen(hz: r.hz, mode: r.mode) }.help("Go to this frequency and listen live").disabled(!model.running)
                        }
                        .labelStyle(.iconOnly)
                    } else {
                        Picker("Play", selection: Binding(get: { model.playing ?? .live }, set: { $0 == .live ? model.listen(s) : model.playLoop(s) })) {
                            Text("Live").tag(AppModel.Playing.live)
                            Text("Recording").tag(AppModel.Playing.loop)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize().disabled(s.loop == nil)
                    }
                    if model.playing == .loop {
                        let saved = model.savedLoop(s)
                        Button(saved == nil ? "Save to Library" : "Saved", systemImage: saved == nil ? "books.vertical" : "books.vertical.fill") { model.saveLoop(s) }.disabled(saved != nil)
                    }
                    HStack { Image(systemName: "speaker.wave.2"); Slider(value: $model.volumeHere, in: 0...1).frame(width: 120) }.accessibilityLabel("Volume").help("The volume on this frequency. It is remembered.")
                    HStack {
                        Menu {
                            Picker("Noise filter on this frequency", selection: $model.filteringHere) { ForEach(VoiceFilter.Use.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline)
                            Picker("Noise to take away", selection: $model.strengthHere) { ForEach(VoiceFilter.Strength.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline).disabled(model.filteringHere == .off)
                            if model.habit != nil { Divider(); Button("Use the General Settings Here") { model.forgetHabit() } }
                        } label: { Label("Noise filter", systemImage: model.isFiltering ? "person.wave.2.fill" : "person.wave.2") }
                        .labelStyle(.iconOnly).fixedSize().help(model.isFiltering ? "The noise filter is on" : "The noise filter is off for this signal")
                        if let r = model.playingRecording { ShareLink(item: model.file(r)) { Label("Share", systemImage: "square.and.arrow.up") }.labelStyle(.iconOnly) }
                        else if s.loop != nil, !s.isByHand { ShareLink(item: model.loopFile(s)) { Label("Share", systemImage: "square.and.arrow.up") }.labelStyle(.iconOnly) }
                        Button("Stop", systemImage: "stop.fill") { model.stopPlaying() }
                    }
                }
                .fixedSize()
            }
            .padding(16).frame(height: 170).background(.bar)
        }
    }

    private func state(_ s: Signal) -> String {
        if let r = model.playingRecording { return "Recorded at \(r.start.formatted(date: Calendar.current.isDateInToday(r.start) ? .omitted : .abbreviated, time: .standard)), \(length(r.seconds))" }
        if model.playing == .loop, let l = s.loop { return "Replaying \(Int(l.seconds)) s, recorded until \(clock(l.recorded)), \(ago(l.recorded))" }
        let strength = "\(Int(max(0, model.level.snr))) dB above the noise"
        if !model.level.open, s.mode == .nfm || s.mode == .am { return "Quiet now. You’ll hear the next transmission." }
        return "Live, \(strength)"
    }
}

/// The shape of the recording being played. A click or a drag goes to another place in it.
private struct LoopView: View {
    @Environment(AppModel.self) private var model
    let signal: Signal
    @State private var drag: Double?

    var body: some View {
        let outline = model.outline, seconds = model.playingSeconds
        TimelineView(.animation(minimumInterval: 0.05)) { _ in
            let at = drag ?? min(1, model.progress)
            VStack(spacing: 6) {
                GeometryReader { geo in
                    Canvas { g, size in
                        let bars = Outline.fit(outline, Int(size.width / 4)), wide = size.width / Double(max(1, bars.count)), middle = size.height / 2
                        for (k, v) in bars.enumerated() {
                            let h = max(2, Double(v) * size.height), x = Double(k) * wide
                            g.fill(Path(roundedRect: CGRect(x: x, y: middle - h / 2, width: max(1, wide - 1.5), height: h), cornerRadius: 1),
                                   with: .color((x + wide / 2) / size.width <= at ? signal.category.color : .secondary.opacity(0.35)))
                        }
                        g.fill(Path(CGRect(x: min(size.width - 2, at * size.width), y: 0, width: 2, height: size.height)), with: .color(.primary))
                    }
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag = max(0, min(1, $0.location.x / geo.size.width)) }
                        .onEnded { model.progress = max(0, min(1, $0.location.x / geo.size.width)); drag = nil })
                }
                .frame(minHeight: 24, maxHeight: 92)
                .help("Click to play from there")
                .accessibilityElement().accessibilityLabel("Position").accessibilityValue("\(Int(at * seconds)) of \(Int(seconds)) seconds")
                .accessibilityAdjustableAction { model.progress = max(0, min(0.99, model.progress + ($0 == .increment ? 0.05 : -0.05))) }
                HStack(spacing: 0) {
                    Text(place(at * seconds)).monospacedDigit().fixedSize()
                    Spacer(minLength: 6)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { if model.playing == .loop { EarlierRecordings(signal: signal).fixedSize() }; repeats.labelStyle(.titleOnly).fixedSize() }
                        HStack(spacing: 6) { if model.playing == .loop { EarlierRecordings(signal: signal, isSmall: true).fixedSize() }; repeats.toggleStyle(.button).labelStyle(.iconOnly).fixedSize() }
                    }
                    Spacer(minLength: 6)
                    Text(place(seconds)).monospacedDigit().fixedSize()
                }
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var repeats: some View {
        @Bindable var model = model
        return Toggle("Repeat", systemImage: "repeat", isOn: $model.repeats).help(model.playing == .loop ? "Play it again and again" : "When off, the next recording follows")
    }
    private func place(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}

private struct WaterfallView: View {
    @Environment(AppModel.self) private var model
    let signal: Signal

    var body: some View {
        GeometryReader { geo in
            let w = model.waterfall, scale = geo.size.width / Waterfall.span
            let middle = geo.size.width / 2 + (signal.hz - w.centre) * scale
            let width = max(3, signal.mode.width * scale), shift = signal.mode == .usb ? width / 2 : signal.mode == .lsb ? -width / 2 : 0
            ZStack(alignment: .topLeading) {
                Color(red: 0.04, green: 0.086, blue: 0.133)
                if let image = w.image {
                    Image(decorative: image, scale: 1).resizable()
                    Rectangle().stroke(.white, lineWidth: 1.5).frame(width: width + 4, height: geo.size.height).offset(x: middle + shift - width / 2 - 2)
                }
            }
            .clipShape(.rect(cornerRadius: 8)).contentShape(.rect)
            .onTapGesture { p in
                let hz = w.centre + (p.x - geo.size.width / 2) / scale
                let near = model.signals.filter { $0.playable }.min { abs($0.hz - hz) < abs($1.hz - hz) }
                if let near, abs(near.hz - hz) < 12 / scale { model.listen(near) } else { model.listen(hz: (hz / 100).rounded() * 100) }
            }
            .help("Click a bright streak to hear it")
        }
        .accessibilityLabel("Waterfall of the signals around \(megahertz(signal.hz))")
    }
}
