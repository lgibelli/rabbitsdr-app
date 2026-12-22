import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var livesWithoutWarning = false
    @AppStorage("statusSkin") private var skin = StatusSkin.plain
    /// How wide the window is, and how much of it the sidebar takes.
    @State private var width: CGFloat = 1_280
    @State private var left: CGFloat = 262

    /// The narrowest each column gets. Together they fit the narrowest window, or both sides of it would be cut off.
    private enum Least { static let window: CGFloat = 1_060, sidebar: CGFloat = 250, page: CGFloat = 440, detail: CGFloat = 360 }
    /// As the window gets narrower, first the columns beside the page give back what they have to spare, then the page gives way.
    private var widestSidebar: CGFloat { min(max(width - Least.page - Least.detail, Least.sidebar), 400) }
    private var widestDetail: CGFloat { min(max(width - left - 520, Least.detail), 720) }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: Least.sidebar, ideal: min(262, widestSidebar), max: widestSidebar)
        } detail: {
            VStack(spacing: 0) {
                ControlStrip()
                if model.isDemo { DemoBar() }
                if !model.running, !model.signals.isEmpty { notice(offReason, "Start") { model.start() } }
                VStack(spacing: 0) { page }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading).measuresWidth()
            }
            // Should a page ever need more than there is, the rest of the window stays where it is.
            .frame(minWidth: Least.page, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { left = $0 }
            .inspector(isPresented: Binding { model.picked != nil } set: { if !$0 { model.pick(nil) } }) {
                Group { if let s = model.picked { DetailView(signal: s) } else { Color.clear } }
                    .frame(minHeight: 0, maxHeight: .infinity, alignment: .top).inspectorColumnWidth(min: Least.detail, ideal: min(400, widestDetail), max: widestDetail)
            }
            .navigationTitle(model.isDemo ? "SDRSpy Demo" : "SDRSpy").toolbar(removing: .title)     // the room is for what the receiver does
            .toolbar {
                // A radio has its display in the middle, in a frame of its own.
                if skin == .plain {
                    ToolbarItem(placement: .navigation) { StatusLine(isShort: width - left < 850) }
                } else {
                    ToolbarSpacer(.flexible)
                    ToolbarItem { StatusLine(isShort: width - left < 850) }.sharedBackgroundVisibility(.hidden)
                }
                ToolbarSpacer(.flexible)
                ToolbarItem {
                    if model.running {
                        Button(model.paused ? "Resume" : "Pause", systemImage: model.paused ? "play.fill" : "pause.fill") { model.togglePause() }.help(model.paused ? "Let the receiver go on" : "Let the receiver rest")
                    } else {
                        Button("Start Receiver", systemImage: "play.fill") { model.toggleReceiver() }.help("Start the receiver")
                    }
                }
                ToolbarItem {
                    SettingsLink { Label("Settings", systemImage: "gearshape") }.help("Settings: where you are, recordings, sound, what goes online (⌘,)")
                }
            }
            .searchable(text: $model.query, prompt: "Name, band or frequency")
        }
        .frame(minWidth: Least.window, maxWidth: .infinity, minHeight: 700, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Until a choice is made nothing is recorded, and the question comes back at the next start.
        .sheet(isPresented: Binding { !model.isDemo && model.recordingChoice == nil } set: { _ in }) { LawNotice { model.chooseRecording($0) } }
        // Listening live stops everything else, which isn't obvious the first time.
        .sheet(isPresented: Binding { model.backToScanning != nil } set: { if !$0, model.backToScanning != nil { model.answerLongLive(.thisTime) } }) { LongLiveSheet() }
        .confirmationDialog("Listening live stops the scanning", isPresented: Binding { model.asksLive != nil } set: { if !$0 { model.stayScanning(warnAgain: !livesWithoutWarning) } },
                            presenting: model.asksLive) { s in
            Button("Listen Live") { model.goLive(s, warnAgain: !livesWithoutWarning) }
            Button("Cancel", role: .cancel) { model.stayScanning(warnAgain: !livesWithoutWarning) }
        } message: { s in
            Text("While you listen to \(megahertz(s.hz)), the receiver can’t pick up anything on other frequencies: no planes, ships, voices, messages or sensors. It stays like this until you go back to scanning" + (model.longLive == .stay ? "." : model.longLive == .goBack ? ", or for five minutes at most." : ". After five minutes it asks, and goes back by itself a minute later."))
        }
        .dialogSuppressionToggle(isSuppressed: $livesWithoutWarning)
        .splash($model.splash)
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .howItWorks: HowItWorksPage()
        case .famous: FamousView()
        case .library, .recordings: RecordingsView(page: model.page!)
        case .subject(.people) where !model.recordings.isEmpty: PeoplePage()
        case .now where model.running || !model.diary.isEmpty: NowPage()
        // What was kept can be seen without a receiver.
        case .bookmarks where !model.bookmarks.all.isEmpty: BookmarksPage()
        case .subject(.images) where !model.images.isEmpty: SubjectPage(subject: .images)
        case .subject(.data) where !model.messages.isEmpty: SubjectPage(subject: .data)
        case .subject(.satellites): SubjectPage(subject: .satellites)
        case _ where !model.running && model.signals.isEmpty: welcome
        case .now: NowPage()
        case .subject(let s): SubjectPage(subject: s)
        case .bookmarks: BookmarksPage()
        case .everything:
            PageHeader("All signals", "Everything the receiver has found, over the whole dial. Click one to hear it.", about: .reach)
            Divider()
            SignalsView(.all)
        case .today, nil: TodayPage()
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

/// Once, at the first start: what may be received is up to the law of each country, and the app records by itself.
private struct LawNotice: View {
    let choose: (Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Before you listen").font(.title2.weight(.semibold))
            Text("The law about listening differs from country to country. In many places anyone may listen to broadcasts, radio amateurs and weather services, but not to every conversation, and some countries forbid recording or passing on what wasn’t meant for the public.")
            Text("SDRSpy can record the conversations it finds and write down what is said, all on this Mac. It does that only if you choose it. Without it, you can still tune in and listen live, and planes, ships, sensors, messages and pictures work as before. You can change this later in Settings or in the receiver’s plan.")
            Text("Please check what applies where you are.")
            HStack {
                Spacer()
                Button("Record Conversations") { choose(true) }
                Button("Listen Without Recording") { choose(false) }.keyboardShortcut(.defaultAction)
            }.padding(.top, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24).frame(width: 440)
        .interactiveDismissDisabled()
    }
}

/// What the receiver does, on every page. A click opens its plan below it, without leaving the page.
/// What the receiver does right now. What it takes turns between is lit in the sidebar.
/// It looks as chosen in Settings: plain, or like the display of a radio.
private struct StatusLine: View {
    @Environment(AppModel.self) private var model
    let isShort: Bool
    @AppStorage("statusSkin") private var skin = StatusSkin.plain
    @AppStorage("rabbit") private var showsRabbit = true
    var body: some View {
        HStack(spacing: 8) {
            // On the blue of the icon, as tall as the display beside it: on the toolbar alone the cream head would fade.
            if showsRabbit {
                let side: CGFloat = skin == .plain ? 32 : 36
                RabbitView(mood: model.rabbitMood, dial: model.dial, wave: RabbitView.cream)
                    .frame(width: side, height: side).background(RabbitView.blue).clipShape(.rect(cornerRadius: side / 4))
                    .padding(.leading, skin == .plain ? 2 : 0)
            }
            Group {
                switch skin {
                case .plain: PlainStatus(isShort: isShort)
                case .amber: RadioDisplay(look: .amber, isShort: isShort)
                case .glow: RadioDisplay(look: .glow, isShort: isShort)
                }
            }
            .help(model.modeDetail).accessibilityElement(children: .combine)
        }
    }
}

/// The pages, by subject, and the subjects by how far their waves come.
private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    /// A row of only voices, while recording them hasn't been chosen.
    @State private var asksToRecord: (name: String, turnable: Turnable)?
    /// Messages count over the time their page shows, so that the number beside the row is the number on the page.
    @AppStorage("mapSpan") private var messageSpan = MessagesPage.Span.day

    var body: some View {
        @Bindable var model = model
        let counts = model.counts, here = model.subjectNow
        VStack(spacing: 0) {
            List(selection: $model.page) {
                Label("Now", systemImage: "book.pages").tag(AppModel.Page.now)
                Label("Today", systemImage: "sun.max").tag(AppModel.Page.today)
                ScanRow()
                ForEach(Distance.allCases, id: \.self) { r in
                    Section { ForEach(Subject.all(r)) { row($0, counts, here) } } header: { HStack(spacing: 5) { Text(r.title); Text(r.hint).fontWeight(.regular).foregroundStyle(.tertiary) } }
                }
                Section("Near and far") {
                    ForEach(Subject.all(nil)) { row($0, counts, here) }
                    TurnRow(title: "All signals", symbol: "dot.radiowaves.left.and.right", color: .accentColor, turnable: .sweep, isHere: model.doing == .sweep, badge: nil) { asksToRecord = ($0, $1) }
                        .tag(AppModel.Page.everything)
                }
                Section("Kept") {
                    Label("Bookmarks", systemImage: "bookmark").tag(AppModel.Page.bookmarks)
                    Label("Library", systemImage: "books.vertical").badge(model.library.count { !$0.heard }).tag(AppModel.Page.library)
                    Label("All recordings", systemImage: "waveform").tag(AppModel.Page.recordings)
                }
                Section("Learn") {
                    Label("Famous signals", systemImage: "star").tag(AppModel.Page.famous)
                    Label("How it works", systemImage: "book").tag(AppModel.Page.howItWorks)
                }
            }
            // At the foot, where it stays while the rows scroll.
            AntennaBox()
        }
        // As for the pages: the rows scroll rather than make the sidebar taller than the window.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .confirmationDialog("Listening for voices records whoever talks", isPresented: Binding { asksToRecord != nil } set: { if !$0 { asksToRecord = nil } }, presenting: asksToRecord) { a in
            Button("Record Conversations") { model.chooseRecording(true); model.turn(a.turnable, on: true) }
        } message: { a in
            Text("You chose to listen without recording. Taking turns with \(a.name) needs recording to be on, from now on, until you switch it off in Settings.")
        }
    }

    private func row(_ s: Subject, _ counts: [Subject: Int], _ here: Subject?) -> some View {
        TurnRow(title: s.title, symbol: s.symbol, color: s.color, turnable: s.turnable, isHere: s == here, badge: badge(s, counts)) { asksToRecord = ($0, $1) }
            .tag(AppModel.Page.subject(s))
    }
    private func badge(_ s: Subject, _ counts: [Subject: Int]) -> String? {
        func number(_ n: Int) -> String? { n == 0 ? nil : "\(n)" }
        switch s {
        case .sensors: return number(model.sensors.count + model.cars.count)
        case .aircraft: return number(model.canHear(.planes) && model.isOn(.planes) ? model.inSight(.planes).count : counts[s] ?? 0)
        case .ships: return number(model.crafts(.ships).count)
        case .masts: return number(model.carriers.count)
        case .satellites: return model.nextPass.map { $0.rises <= Date() ? "now" : moment($0.rises) }
        case .people: let new = model.newConversations; return new > 0 ? "\(new) new" : nil   // shown as a blue count
        case .data: let since = messageSpan.start; return number(model.messages.count { $0.time >= since })
        case .images: return number(model.images.count)
        default: return number(counts[s] ?? 0)
        }
    }
}

/// Above the rows with switches: how many of them the receiver takes turns between, and a button for all of them at once.
/// Not a page, so it can't be selected, and it looks like a heading rather than a row.
private struct ScanRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let n = model.turnedOn, all = n.of > 0 && n.on == n.of
        HStack(spacing: 6) {
            Text("Scan").fontWeight(.semibold)
            Text(n.on == 0 ? "nothing on" : all ? "all \(n.of) on" : "\(n.on) of \(n.of) on").monospacedDigit()
            Spacer(minLength: 4)
            Button(all ? "All Off" : "All On") { model.turnAll(on: !all) }
                .controlSize(.small)
                .help(all ? "Switch off every row below. The receiver then waits until you switch one on." : "Switch on every row below, so the receiver takes turns between all of them")
        }
        .font(.callout).foregroundStyle(.secondary)
        .padding(.top, 6)
        .selectionDisabled()
        .accessibilityElement(children: .contain).accessibilityLabel("Scan, \(n.on) of \(n.of) rows on")
    }
}

/// A row of the sidebar: its page, whether the receiver is there right now, and a switch for whether it takes turns with it.
/// What is left out fades, and so does what this receiver can't reach, which has no switch.
private struct TurnRow: View {
    @Environment(AppModel.self) private var model
    let title: String, symbol: String, color: Color
    let turnable: Turnable?
    let isHere: Bool
    let badge: String?
    /// Recording has to be chosen first.
    let asks: (String, Turnable) -> Void

    var body: some View {
        let state = turnable.map(model.state), faded = state == .off || state == .cannot
        HStack(spacing: 6) {
            Label {
                HStack(spacing: 6) {
                    Text(title)
                    if isHere { Circle().fill(.green).frame(width: 6, height: 6).help("The receiver is here right now").accessibilityLabel("The receiver is here right now") }
                    Spacer(minLength: 4)
                    if let badge, badge.hasSuffix(" new") {
                        // What hasn't been looked at yet, as Mail counts unread mail.
                        Text(badge.dropLast(4)).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Color.accentColor))
                            .help("\(badge.dropLast(4)) new conversations").accessibilityLabel(badge)
                    } else if let badge { Text(badge).foregroundStyle(.secondary).monospacedDigit() }
                }
            } icon: { Image(systemName: symbol).foregroundStyle(color) }
            .opacity(faded ? 0.45 : 1)
            .help(state == .cannot ? "The \(model.receiver.rawValue) can’t receive this. It needs an RTL-SDR." : state == .off ? "Left out, so the others come round more often" : "")
            if let turnable, let state, state != .cannot {
                Toggle(title, isOn: Binding(get: { state == .on }, set: { _ in flip(turnable) }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .help(state == .on ? "The receiver takes turns with \(title). Switch off to leave it out, so the others come round more often." : "Switch on to let the receiver take turns with \(title) again")
                    .accessibilityLabel("Take turns with \(title)")
            }
        }
        .contextMenu {
            if let turnable, let state, state != .cannot {
                Button(state == .on ? "Leave Out" : "Take Turns With It") { flip(turnable) }
            }
        }
    }

    private func flip(_ t: Turnable) { if !model.flip(t) { asks(title, t) } }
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

/// The map: the receiver's range in two or three parts, with every known signal at its frequency.
struct MapView: View {
    @Environment(AppModel.self) private var model
    let choice: Choice

    private var strips: [(strip: Strip, window: ClosedRange<Double>, marks: [Double])] {
        let all = [(model.hf, [5.0, 10, 15, 20, 25, 30]), (model.vhf, (model.uhf == nil ? [] : [60]) + [80, 100, 120, 140, 160, 180, 200, 220, 240, 260])] + (model.uhf.map { [($0, [432.0, 434, 436, 438, 440, 442, 444, 446, 448, 450])] } ?? [])
        // Where a subject never is, there's nothing to see.
        let listed = model.listed(choice).map(\.hz)
        return all.filter { s, _ in BandPlan.bands.contains { choice.fits($0) && s.range.contains($0.range.lowerBound) } || listed.contains { s.range.contains($0) } }
            .map { s, marks in
                // Zoomed in where the page's bands are.
                let window = choice.window(in: s.range, signals: listed)
                return (s, window, window == s.range ? marks : Choice.marks(window))
            }
    }
    var body: some View {
        let shown = strips
        VStack(spacing: 10) { ForEach(shown, id: \.strip.range) { StripView(strip: $0.strip, window: $0.window, marks: $0.marks, choice: choice) } }
            .frame(minHeight: 55 * CGFloat(max(1, shown.count)), maxHeight: 100 * CGFloat(shown.count))
    }
}

private struct StripView: View {
    @Environment(AppModel.self) private var model
    let strip: Strip
    /// The part of the strip shown.
    let window: ClosedRange<Double>
    let marks: [Double], choice: Choice
    @State private var hover: CGPoint?

    private var here: [Signal] {
        model.listed(choice).filter { window.contains($0.hz) }
    }
    private func fraction(_ hz: Double) -> Double { (hz - window.lowerBound) / (window.upperBound - window.lowerBound) }
    private func position(_ s: Signal, _ size: CGSize) -> CGPoint {
        CGPoint(x: fraction(s.hz) * size.width, y: height(s.snr, size))
    }
    private func label(_ m: Double) -> String { m.formatted(.number.precision(.fractionLength(Choice.decimals(marks))).grouping(.never)) }
    private func height(_ level: Float, _ size: CGSize) -> Double {
        let bottom = size.height - 20
        return bottom - Double(max(0, min(60, level))) / 60 * (bottom - 8)
    }
    private func nearest(_ p: CGPoint, _ size: CGSize) -> Signal? {
        here.map { ($0, hypot(position($0, size).x - p.x, (position($0, size).y - p.y) * 0.5)) }.filter { $0.1 < 18 }.min { $0.1 < $1.1 }?.0
    }
    private var receiver: Double? {
        switch model.activity {
        case .sweeping(let hz), .recording(let hz, _), .listening(let hz), .patrolling(let hz), .following(let hz, _), .decoding(let hz, _): window.contains(hz) ? hz : nil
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
                .onTapGesture { p in if let s = nearest(p, size), model.canOpen(s) { model.open(s) } }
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
        .accessibilityLabel("Map of \(here.count) signals from \(label(window.lowerBound / 1e6)) to \(label(window.upperBound / 1e6)) megahertz. The list below has the same signals.")
    }

    private func draw(_ g: inout GraphicsContext, _ size: CGSize, _ found: Signal?) {
        let bottom = size.height - 20
        for b in BandPlan.bands where strip.range.contains(b.range.lowerBound) && b.range.overlaps(window) {
            let x = fraction(b.range.lowerBound) * size.width, w = max(1, fraction(b.range.upperBound) * size.width - x)
            let on = choice.fits(b)
            g.fill(Path(CGRect(x: x, y: 0, width: w, height: bottom)), with: .color(b.category.color.opacity(on ? 0.09 : 0.02)))
            g.fill(Path(CGRect(x: x, y: bottom, width: w, height: 3)), with: .color(b.category.color.opacity(on ? 0.9 : 0.2)))
        }
        for m in marks {
            let x = fraction(m * 1e6) * size.width
            guard m == marks.last || x < size.width - 75 else { continue }      // the last one has the unit and needs room
            g.draw(Text(m == marks.last ? "\(label(m)) MHz" : label(m)).font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: x, y: size.height - 8),
                   anchor: x > size.width - 30 ? .trailing : .center)
        }
        var area = Path()
        area.move(to: CGPoint(x: 0, y: bottom))
        // One column of the strip either side of the window, so that the shape runs to the edges.
        let n = Double(Strip.columns), first = max(0, Int(strip.fraction(window.lowerBound) * n) - 1), last = min(Strip.columns - 1, Int(strip.fraction(window.upperBound) * n) + 1)
        for i in first...last { area.addLine(to: CGPoint(x: fraction(strip.range.lowerBound + (Double(i) + 0.5) / n * strip.span) * size.width, y: height(strip.levels[i], size))) }
        area.addLine(to: CGPoint(x: size.width, y: bottom))
        g.fill(area, with: .color(.primary.opacity(0.16)))
        if let hz = receiver {
            let x = fraction(hz) * size.width
            g.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: bottom)), with: .color(.primary.opacity(0.7)))
        }
        for s in here {
            let p = position(s, size), big = s.id == found?.id || s.id == model.picked?.id
            let r = big ? 6.0 : 4.0, old = Date().timeIntervalSince(s.lastSeen) > 1_800
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            g.stroke(dot, with: .color(Color(nsColor: .textBackgroundColor)), lineWidth: 3)
            g.fill(dot, with: .color(s.category.color.opacity(old || s.bare ? 0.4 : 1)))
        }
    }
}

struct SignalList: View {
    @Environment(AppModel.self) private var model
    let choice: Choice
    /// Only those with a bookmark, for their own page.
    var onlyMarked = false

    var body: some View {
        let marked = model.bookmarked(choice), shown = onlyMarked ? marked : model.shown(choice), others = onlyMarked ? [] : marked.isEmpty ? shown : shown.filter { model.bookmarks.at($0) == nil }
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                // Bookmarks not received lately are lines as well.
                HStack { counts(marked.count + others.count); Spacer(minLength: 24); controls }
                VStack(spacing: 6) { HStack { counts(marked.count + others.count); Spacer() }; HStack { Spacer(); controls } }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            if shown.isEmpty, marked.isEmpty {
                let weaker = model.weaker(choice)
                Group {
                    if weaker > 0 {
                        ContentUnavailableView {
                            Label("Nothing this strong", systemImage: "waveform.slash")
                        } description: { Text(weaker == 1 ? "One weaker signal is hidden." : "\(weaker) weaker signals are hidden.") }
                        actions: { Button("Show Any Strength") { model.strengths[choice.subject] = Strengths.any } }
                    } else if choice.subject == .satellites, model.firstSweep == nil {
                        ContentUnavailableView("No satellite above you right now", systemImage: "cloud.sun.rain",
                                               description: Text(model.watchesSatellites ? "Weather satellites pass a few times a day, for about ten minutes. The app watches for them and keeps their pictures."
                                                                                         : "Receiving weather pictures is switched off in the receiver’s plan."))
                    } else {
                        ContentUnavailableView(model.firstSweep == nil ? "Nothing here right now" : "Still looking", systemImage: "waveform.slash",
                                               description: Text(model.firstSweep == nil ? "Many signals come and go. The receiver keeps checking." : "Signals appear here as they are found."))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if onlyMarked { rows(marked) } else {
                        if !marked.isEmpty { Section("Bookmarks") { rows(marked) } }
                        if marked.isEmpty { rows(others) } else if !others.isEmpty { Section("Other signals") { rows(others) } }
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden).id(model.asked)
            }
        }
    }

    private func rows(_ list: [Signal]) -> some View { ForEach(list) { s in SignalRow(signal: s).id("\(s.id) \(s.text != nil || model.words(s) != nil)").listRowInsets(.init(top: 0, leading: 8, bottom: 0, trailing: 8)) } }

    @ViewBuilder private func counts(_ n: Int) -> some View {
        let more = onlyMarked ? 0 : model.unlisted(choice)
        Text(onlyMarked ? n == 1 ? "1 bookmark" : "\(n) bookmarks" : n == 1 ? "1 signal" : "\(n) signals").foregroundStyle(.secondary)
        if more > 0 {
            Text(model.showsAll ? "\(more) of them with nothing to hear or read" : "\(more) more with nothing to hear or read").foregroundStyle(.secondary)
                .help("Somebody transmitted, or something nearby caused interference, but it was gone before it could be recorded.")
            Button(model.showsAll ? "Hide" : "Show") { model.showsAll.toggle() }.buttonStyle(.link)
        }
        if !onlyMarked, let n = model.waiting(choice) { Waiting(new: n).padding(.leading, 12) }
    }

    @ViewBuilder private var controls: some View {
        @Bindable var model = model
        let least = model.strengths[choice.subject], weaker = model.weaker(choice)
        if !onlyMarked { HStack(spacing: 8) {
            Text(least == Strengths.any ? "Any strength" : "At least \(least) dB" + (weaker > 0 ? ", \(weaker) hidden" : "")).monospacedDigit()
            Slider(value: Binding(get: { Double(least) }, set: { model.strengths[choice.subject] = Int($0.rounded()) }), in: Double(Strengths.any)...Double(Strengths.most)) { Text("Least strength") }
                .labelsHidden().frame(width: 110)
        }
        .help("Hides weaker signals on this page and its map. What the app has read, such as a station’s name, always stays. Everything is still received and recorded.") }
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

    @Environment(\.isNarrow) private var isNarrow

    var body: some View {
        let s = signal, mark = model.bookmarks.at(s), playing = model.playing != nil && (model.current?.id == s.id || s.isAway && model.current.map { $0.isByHand && $0.hz == s.hz && $0.mode == s.mode } == true)
        let active = playing || model.picked?.id == s.id, live = playing && model.playing == .live, replays = playing && model.playing == .loop
        HStack(spacing: 12) {
            Button { model.open(s) } label: {
                HStack(spacing: 12) {
                    Image(systemName: live ? "speaker.wave.2.fill" : replays ? "stop.fill" : over && s.loop != nil ? "play.fill" : s.category.symbol)
                        .foregroundStyle(s.category.color).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(megahertz(s.hz)).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1)
                        Text(title(s, mark?.name))
                            .font(.callout).foregroundStyle(s.station != nil && s.mode == .wfm ? .primary : .secondary).lineLimit(1)
                            .help(isLost ? "\(s.station!) isn’t in OurAirports’ list of aircraft beacons on this frequency, so it can’t be put on the map. It may be new, or have a new name." : "")
                        if isNarrow { says(s) }
                    }
                    .layoutPriority(1)
                    if !isNarrow { says(s).frame(minWidth: 70, alignment: .leading).padding(.leading, 12) }
                    Spacer(minLength: 8)
                    if s.isAway { Text("Not received lately").foregroundStyle(.secondary).help("The bookmark stays. As soon as something is received here, it appears again.") } else if isNarrow {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(Int(s.snr)) dB").monospacedDigit().help("Strength above the noise")
                            lastSeen(s)
                        }
                        .fixedSize()
                    } else {
                        Text("\(Int(s.snr)) dB").monospacedDigit().frame(width: 52, alignment: .trailing).help("Strength above the noise")
                        VStack(alignment: .trailing, spacing: 2) {
                            lastSeen(s)
                            if let u = model.usage(of: s), let n = u.transmissions, let t = u.airtime {
                                Text("\(n)×, \(length(t))").font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                                    .help("\(n == 1 ? "One transmission" : "\(n) transmissions") received here, \(length(t)) in all, since \(clock(u.counted ?? u.since)). People talking, under Frequencies, compares them all.")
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
                  ?? (s.isDABStation ? (model.canPlay(s) ? "A station of a DAB block. A click tunes in" : s.playable ? "DAB blocks are 1.5 MHz wide; this receiver hears 0.77 MHz at once. An RTL-SDR can play it"
                                        : "An old DAB station, which the app can’t play. Show what was read")
                      : s.playable ? "Nothing recorded here, so a click tunes in" : s.ensemble != nil ? "Show its stations and what they say is playing"
                      : model.receiver == .rtlsdr ? "Its stations are read when the receiver comes by" : "DAB blocks are 1.5 MHz wide; this receiver hears 0.77 MHz at once"))
            Group {
                if live { Button("Stop", systemImage: "stop.fill") { model.stopPlaying() }.help("Stop listening here") }
                else if s.playable {
                    Button("Tune In", systemImage: "antenna.radiowaves.left.and.right") { model.listen(s) }.disabled(!model.running || !model.canPlay(s))
                        .help(model.canPlay(s) ? (s.isDABStation ? "Go to this station and listen live" : "Go to this frequency and listen live") : "Only an RTL-SDR takes in a whole DAB block")
                }
            }
            .buttonStyle(.bordered).fixedSize().frame(width: 92, alignment: .trailing)
            // A bookmark keeps a frequency, and all stations of a DAB block share theirs.
            if s.isDABStation { Color.clear.frame(width: 20) } else { BookmarkButton(signal: s).font(.title3) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 48 }
        .background(active ? AnyShapeStyle(s.category.color.opacity(0.16)) : over ? AnyShapeStyle(.primary.opacity(0.05)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
        .opacity(Date().timeIntervalSince(s.lastSeen) > 1_800 ? 0.6 : 1)
        .onHover { over = $0 }
        .contextMenu {
            Button("Show Details") { model.pick(s) }
            if !s.isDABStation {
                Button(mark == nil ? "Bookmark" : "Remove Bookmark") { model.bookmark(s, mark == nil) }
                Button(mark?.name == nil ? "Bookmark with a Name…" : "Rename…") { name = mark?.name ?? ""; editsName = true }
                EarlierRecordings(signal: s)
                if model.plan.blocks(s.hz) { Button("Record Conversations Here Again") { model.unblock(s.hz) } } else { Button("Never Record Conversations Here") { model.block(s.hz, s.station ?? s.name) } }
            }
        }
        .alert("Name of the bookmark", isPresented: $editsName) {
            TextField("Who or what is it?", text: $name)
            Button("Save") { model.rename(s, name) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("\(megahertz(s.hz)) is listed first, under this name.") }
    }

    private func title(_ s: Signal, _ given: String?) -> String {
        let name: String
        if model.isAirport(s) { name = "\(s.title), airport information" }
        else if s.isDABStation { name = (s.station ?? "Name not read yet") + (s.playable ? "" : s.dabStation?.plus == false ? ", old DAB, can’t be played" : ", not known yet how it’s sent") }
        else if let t = s.station {
            if s.mode == .wfm { name = t }
            else if s.band == Detector.dabBand { name = "\(s.name): \(t)" }
            else if s.name.components(separatedBy: ", ").contains(t) { name = s.name }
            else { name = "\(s.name), identifies as \(t)" + (isLost ? ", place unknown" : "") }
        }
        else if s.own == true { name = s.title }
        else if s.bare { name = "\(s.title): carrier only, probably interference" }
        else if s.band == Detector.dabBand { name = "\(s.title), digital radio" + (model.receiver == .rtlsdr ? "" : ", too wide for this receiver") }
        else if !s.playable { name = "\(s.title), too wide for this receiver to play" }
        else { name = s.mode == .wfm ? s.name : "\(s.title), \(s.modeTitle)" }
        return (given.map { "\($0), " } ?? "") + name
    }
    /// What it said last, as text.
    @ViewBuilder private func says(_ s: Signal) -> some View {
        if let text = s.text {
            // The time on the right says when something was on the air last, which may be long after the last text.
            let old = s.said.flatMap { s.lastSeen.timeIntervalSince($0) > 120 ? "At \(clock($0)): " : nil }
            (Text(old ?? "").font(.callout) + Text(text.onOneLine).font(s.mode == .cw ? .callout.monospaced() : .callout)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(s.mode == .cw && old == nil ? .head : .tail)
                .help(old == nil ? text : "Received \(clock(s.said!)). Since then something was on the air here, but nothing could be read.\n\n\(text)")
        } else if let words = model.words(s) {
            Text(words).font(.callout).foregroundStyle(.secondary).lineLimit(isNarrow ? 1 : 2).multilineTextAlignment(.leading).help("\(words)\n\nWritten down by the Mac, so expect mistakes.")
        }
    }
    private func lastSeen(_ s: Signal) -> some View { Since(date: s.lastSeen) { Text(ago(s.lastSeen)) }.foregroundStyle(.secondary).help("Last on the air \(s.lastSeen.formatted(date: .abbreviated, time: .standard))") }

    /// What there is to play, and from when.
    private func recording(_ s: Signal) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            if let loop = s.loop {
                Label(length(loop.seconds), systemImage: "play.fill").labelStyle(.titleAndIcon).monospacedDigit()
                Text(clock(loop.recorded)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else if s.isFMRadio {
                Text("Live only").font(.caption).foregroundStyle(.tertiary).help("FM stations play all day, so they aren’t recorded. Tune In plays one live.")
            } else if s.playable, !s.bare, !s.category.isData, s.mode != .lrpt {
                // Finding a signal takes a fifth of a second, recording it a visit of its own.
                let gone = Date().timeIntervalSince(s.lastSeen) > 1_800, comes = model.running && !model.paused && model.isOn(.stations)
                Text(gone || !comes ? "Not recorded" : "No recording yet").font(.caption).foregroundStyle(.tertiary)
                    .help(gone ? "It was seen while searching, but was gone before the receiver came back to record it."
                          : !comes ? "It was seen while searching. The receiver is off or paused, or Radio stations are left out of the receiver’s plan, so it doesn’t come back to record it."
                          : "It was seen while searching. The receiver will come back to record it, strong signals first.")
            }
        }
    }
}

/// Keeps a frequency at the top of its page.
struct BookmarkButton: View {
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
struct EarlierRecordings: View {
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

/// Whatever says how long ago something was. Without this it would stay as it was until something else changes there.
struct Since<Content: View>: View {
    let date: Date
    @ViewBuilder let content: () -> Content
    var body: some View { TimelineView(Steps(date: date)) { _ in content() } }

    /// As often as the words change.
    private struct Steps: TimelineSchedule {
        let date: Date
        func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
            var t = start
            return AnyIterator {
                defer { let age = t.timeIntervalSince(date); t += age < 60 ? 5 : age < 3_600 ? 20 : 300 }
                return t
            }
        }
    }
}
/// For example "3 min ago". It belongs inside `Since`, so that it stays true. In a replay, `now` is the moment shown.
func ago(_ d: Date, at now: Date = Date()) -> String {
    let s = Int(now.timeIntervalSince(d))
    return s < 5 ? "now" : s < 60 ? "\(s) s ago" : s < 3_600 ? "\(s / 60) min ago" : s < 86_400 ? "\(s / 3_600) h ago" : "\(s / 86_400) d ago"
}

/// The time of day, with the date unless it was today.
func clock(_ d: Date) -> String {
    d.formatted(Calendar.current.isDateInToday(d) ? .dateTime.hour().minute() : .dateTime.day().month(.abbreviated).hour().minute())
}

/// The shape of the recording being played. A click or a drag goes to another place in it.
struct LoopView: View {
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
        Toggle("Repeat", systemImage: "repeat", isOn: Binding(get: { model.repeats }, set: { model.chooseRepeat($0) })).help(model.playing == .loop ? "Play it again and again" : model.playsAll ? "When off, the next recording follows" : "Play it again at its end")
    }
    private func place(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}

struct WaterfallView: View {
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

/// After five minutes live: the receiver goes back to scanning in a minute, unless told to stay. It closes by itself.
private struct LongLiveSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TimelineView(.periodic(from: .now, by: 1)) { t in
                let left = max(0, Int((model.backToScanning ?? t.date).timeIntervalSince(t.date).rounded(.up)))
                Text("Going back to scanning in \(left) s").font(.title2.weight(.semibold)).monospacedDigit()
            }
            Text("You have been listening live" + (model.current.map { " to \(megahertz($0.hz))" } ?? "") + " for five minutes. Meanwhile the receiver picks up nothing else: no planes, ships, voices, messages or sensors. Keep listening live?")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Always") { model.answerLongLive(.always) }.help("Keep listening, and never ask again")
                Button("This Time") { model.answerLongLive(.thisTime) }.keyboardShortcut(.defaultAction).help("Keep listening, and ask again the next time you listen live")
                Button("For Today") { model.answerLongLive(.today) }.help("Keep listening, and don’t ask again until tomorrow")
                Button("Never") { model.answerLongLive(.never) }.help("Go back to scanning now, and from now on after five minutes without asking")
            }
            Text("You can change this again in Settings, under Receiver.").font(.callout).foregroundStyle(.secondary)
        }
        .padding(22).frame(width: 440)
    }
}
