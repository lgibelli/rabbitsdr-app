import SwiftUI

/// Everything read from digital modes, newest first.
struct MessagesView: View {
    @Environment(AppModel.self) private var model
    var messages: [Message]
    var waiting = "Nothing read yet"
    var detail = "The receiver visits the digital frequencies in turn. Tune in to one to stay there."
    /// What a click on a message does, if anything.
    var pick: ((Message) -> Void)?
    /// Leaves out what the page says anyway, so that the messages themselves have room.
    var isNarrow = false
    @State private var selected: UUID?

    var body: some View {
        if messages.isEmpty { ContentUnavailableView(waiting, systemImage: "text.bubble", description: Text(detail)) } else {
            VStack(spacing: 0) {
                Table(messages, selection: $selected) {
                    TableColumn("Time") { m in
                        Text(m.time, format: Calendar.current.isDateInToday(m.time) ? .dateTime.hour().minute().second() : .dateTime.day().month(.abbreviated).hour().minute()).monospacedDigit().lineLimit(1)
                    }.width(min: 66, ideal: 90, max: 120)
                    if !isNarrow {
                        TableColumn("Mode") { Text($0.kind.rawValue) }.width(60)
                        TableColumn("Frequency") { Text(String(format: "%.3f", $0.hz / 1e6)).monospacedDigit() }.width(66)
                    }
                    TableColumn("Message") { m in Text(m.line).fontWeight(.medium).lineLimit(1).help(m.text).textSelection(.enabled) }
                    TableColumn("What it means") { m in Text(m.meaning).foregroundStyle(.secondary).lineLimit(1).help(m.meaning) }
                    TableColumn("Strength") { m in Text(m.snr.map { "\(Int($0)) dB" } ?? "").monospacedDigit() }.width(58)
                }
                .onChange(of: selected) { if let pick, let m = messages.first(where: { $0.id == selected }) { pick(m) } }
                .frame(minHeight: 60)
                if let m = messages.first(where: { $0.id == selected }), m.isLong {
                    Divider()
                    LongText(text: m.text).frame(maxHeight: 150)
                }
            }
        }
    }
}

/// What the signal being played says, live or in its recording, shown in the way that suits it. Nothing appears where there is nothing to decode.
struct DecodedPanel: View {
    @Environment(AppModel.self) private var model
    @AppStorage("explains") private var explains = true

    /// Whether this kind of signal has a display at all.
    static func suits(_ s: Signal, _ model: AppModel) -> Bool {
        if model.guidance(s) != nil || isNavigation(s) { return true }
        let mark = BandPlan.landmark(near: s.hz)
        // A recording has nothing that still arrives.
        guard model.playing == .live else { return s.mode == .cw && (mark?.isNavy == true || s.text != nil && mark?.isClock != true && mark?.teletype == nil) }
        if model.picture?.signal == s.id || !model.currentMessages.isEmpty { return true }
        return s.category.isData || s.mode == .cw || s.mode == .lrpt || isTyped(s) || mark?.isData == true || mark?.name.contains("packet") == true
    }

    /// Where people type to each other, or somebody does it right now.
    static func isTyped(_ s: Signal) -> Bool { BandPlan.landmark(near: s.hz)?.isTyping == true || s.text.map(Typing.isLive) == true }
    private static func isNavigation(_ s: Signal) -> Bool { s.mode == .am && s.category == .beacon && (108e6...118e6).contains(s.hz) }

    var body: some View {
        if let s = model.current {
            let about = model.explanation(s)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(about.name).font(.headline).lineLimit(1).layoutPriority(1)
                    Text(about.kind).foregroundStyle(.secondary).lineLimit(1).help(about.kind)
                    Spacer()
                    Toggle("How It Works", isOn: $explains).toggleStyle(.button).fixedSize()
                }
                .padding(.horizontal, 16).padding(.vertical, 7)
                Divider()
                GeometryReader { geo in
                    let side = explains ? min(380, max(240, geo.size.width * 0.36)) : 0
                    HStack(spacing: 0) {
                        decoded(s, isNarrow: geo.size.width - side < 600).frame(maxWidth: .infinity, maxHeight: .infinity)
                        if explains {
                            Divider()
                            ScrollView { Explanation(about: about).padding(.horizontal, 16).padding(.vertical, 12) }
                                .frame(width: side).id(about.name)
                        }
                    }
                }
            }
            .frame(height: s.mode == .lrpt || BandPlan.landmark(near: s.hz)?.isClock == true ? 356 : model.guidance(s) != nil ? 316 : 252).frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func decoded(_ s: Signal, isNarrow: Bool) -> some View {
        if model.playing == .live, let p = model.picture, p.signal == s.id { PictureView(picture: p.picture) }
        else if let g = model.guidance(s) { GuidanceView(guidance: g, signal: s) }
        else if Self.isNavigation(s) {
            ContentUnavailableView(model.playing == .live ? "Measuring your direction" : "Your direction isn’t known yet", systemImage: "safari",
                                   description: Text(model.playing == .live ? "It takes a few seconds if this is a beacon and strong enough. Electronics nearby can look like one in the list, but send nothing to measure."
                                                                            : "The app measures it while it receives the beacon, not from the recording. Press Tune In to try now. If nothing appears, it’s too weak, or not a beacon at all."))
        }
        else if BandPlan.landmark(near: s.hz)?.isClock == true { ClockView(signal: s) }
        else if BandPlan.landmark(near: s.hz)?.teletype != nil || Self.isTyped(s) { TeletypeView(signal: s).id(s.id) }
        else if s.mode == .cw { MorseView(signal: s) }
        else if s.mode == .lrpt { SatelliteWaitView(state: model.satellite.flatMap { $0.signal == s.id && Date().timeIntervalSince($0.at) < 30 ? $0.state : nil }) }
        else { MessagesView(messages: model.currentMessages, waiting: "Waiting for a message", detail: waiting(s), isNarrow: isNarrow) }
    }

    private func waiting(_ s: Signal) -> String {
        let name = BandPlan.landmark(near: s.hz)?.name ?? s.name
        if name == "WSPR" { return "Stations begin with every even minute and need almost two minutes. The first result comes after one full turn." }
        if name.contains("FT8") || name.contains("FT4") { return "Stations take turns of 15 seconds. The first result comes after one full turn." }
        if name.contains("SSTV") { return "A picture appears here as soon as somebody sends one." }
        return "Messages are short bursts. They appear here as they arrive."
    }
}

private struct SatelliteWaitView: View {
    @Environment(AppModel.self) private var model
    let state: WeatherSatellite.State?
    var body: some View {
        if let state, state.frames == 0 {
            ContentUnavailableView("A satellite is there, but too weak", systemImage: "antenna.radiowaves.left.and.right",
                                   description: Text("The signal is at \(Int(state.quality.rounded())) dB; a picture needs about 5. It gets stronger as the satellite climbs. An antenna outdoors with a free view of the sky helps most."))
        } else if state != nil { ContentUnavailableView("Receiving a picture", systemImage: "cloud.sun.rain", description: Text("The first lines appear in a few seconds.")) }
        else {
            let next = model.passes(after: Date()).first { $0.rises > Date() }
            ContentUnavailableView("No satellite received right now", systemImage: "cloud.sun.rain",
                                   description: Text((next.map { "The next one passes from \($0.begins) to \(moment($0.sets)). " } ?? "They pass a few times a day for about ten minutes. ") + "You don’t have to wait here: the app looks for them by itself and keeps the pictures."))
        }
    }
}

/// On the page about satellites: the pass going on now, and the pictures of earlier ones.
struct SatellitePictures: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let past = model.images.filter { $0.category == .satellite }, now = model.picture?.signal == model.satellite?.signal ? model.arriving : nil
        if now != nil || !past.isEmpty {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    if let now { ArrivingTile(picture: now, height: 138) }
                    ForEach(past) { ImageTile(recording: $0, height: 138) }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .frame(height: 210)
            Divider()
        }
    }
}

/// Everything that came as a picture, whoever sent it, and below it the frequencies where more may come.
struct ImagesPage: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: String?

    var body: some View {
        let past = model.images, now = model.arriving
        VStack(spacing: 0) {
            if now == nil, past.isEmpty {
                ContentUnavailableView("No images yet", systemImage: "photo", description: Text(expected)).frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
            } else {
                ScrollViewReader { place in
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 340), spacing: 16, alignment: .top)], alignment: .leading, spacing: 18) {
                            if let now { ArrivingTile(picture: now, height: 190) }
                            ForEach(past) { r in
                                ImageTile(recording: r, height: 190, isChosen: chosen == r.id.uuidString, says: megahertz(r.hz) + (r.category == .satellite ? ", weather satellite" : ", sent by an amateur")).id(r.id.uuidString)
                            }
                        }
                        .padding(16)
                    }
                    .onAppear { if let e = model.arrive(.picture) { chosen = e.about; place.scrollTo(e.about, anchor: .center) } }
                }
                .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
            }
            Divider()
            SignalList().frame(minHeight: 80, maxHeight: 190)
        }
    }

    private var expected: String {
        let next = model.passes(after: Date()).first { $0.rises > Date() }
        return "Amateurs send pictures to each other by short wave, mostly on 14.230 MHz and during the day. Each takes one or two minutes. "
            + (next.map { "A weather satellite sends a picture of what it flies over, and the next one passes from \($0.begins) to \(moment($0.sets)). " } ?? "Weather satellites send a picture of what they fly over, a few times a day. ")
            + "The app watches for both."
    }
}

private struct ArrivingTile: View {
    let picture: Picture, height: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let image = picture.image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: height, alignment: .topLeading) }
            Text("Receiving now").bold()
            Text(picture.note ?? "\(Int(picture.progress * 100)) % of a picture in \(picture.mode) format").font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(minWidth: 120, maxWidth: 420, alignment: .leading)
    }
}

private struct ImageTile: View {
    @Environment(AppModel.self) private var model
    let recording: Recording, height: Double
    var isChosen = false
    var says: String?

    var body: some View {
        let r = recording
        Button { NSWorkspace.shared.open(model.file(r)); model.mark([r], heard: true) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Thumbnail(url: model.file(r)).frame(maxHeight: height, alignment: .topLeading)
                    .overlay { if isChosen { Rectangle().stroke(Color.accentColor, lineWidth: 3) } }
                Text(r.start.formatted(Calendar.current.isDateInToday(r.start) ? .dateTime.hour().minute() : .dateTime.weekday().day().month(.abbreviated).hour().minute())).fontWeight(r.heard ? .regular : .bold)
                if let says { Text(says).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                Text(r.note ?? r.text ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1).help(r.note ?? r.text ?? "")
            }
            .frame(minWidth: 120, maxWidth: 420, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain).help("Open the picture")
        .contextMenu {
            ShareLink("Share…", item: model.file(r))
            Button(r.saved ? "Remove from Library" : "Save to Library") { model.save(r, !r.saved) }
            Button("Tune In") { model.listen(hz: r.hz, mode: r.mode) }.disabled(!model.running)
        }
    }
}

/// A small version of a picture on disk. Satellite pictures have millions of points, far too many to read for a list.
struct Thumbnail: View {
    let url: URL
    private static let cache = NSCache<NSURL, NSImage>()
    private var image: NSImage? {
        if let i = Self.cache.object(forKey: url as NSURL) { return i }
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let c = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 800] as CFDictionary) else { return nil }
        let i = NSImage(cgImage: c, size: .zero)
        Self.cache.setObject(i, forKey: url as NSURL)
        return i
    }
    var body: some View { if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) } else { Image(systemName: "photo") } }
}

/// Morse code as dots and dashes that light up while they are heard in the recording. A long text moves along.
struct KeysView: View {
    @Environment(AppModel.self) private var model
    let color: Color
    /// A name that is known, to be shown without lighting up.
    var name: String?

    var body: some View {
        let strip = name.map(KeyStrip.init(name:)) ?? model.keyed, seconds = model.playingSeconds
        TimelineView(.animation(minimumInterval: 1 / 30, paused: name != nil)) { _ in
            let now = strip.at(min(1, model.progress) * seconds)
            Canvas { g, size in
                // A name is made to fit. A long text stays readable and moves instead.
                let fit = (size.width - 16) / strip.width, scale = fit >= 0.6 ? min(1, fit) : 1, width = strip.width * scale, dot = KeyStrip.dot * scale
                let left = fit >= 0.6 ? (size.width - width) / 2 : min(8, max(size.width - width - 8, size.width / 2 - now.x))
                for (k, m) in strip.marks.enumerated() {
                    let box = CGRect(x: left + m.x * scale, y: 11 - dot / 2, width: m.width * scale, height: dot)
                    guard box.maxX > 0, box.minX < size.width else { continue }
                    if now.isOn, k == now.begun - 1 {
                        g.fill(Path(roundedRect: box.insetBy(dx: -5, dy: -5), cornerRadius: dot / 2 + 5), with: .color(color.opacity(0.3)))
                        g.fill(Path(roundedRect: box.insetBy(dx: -1.5, dy: -1.5), cornerRadius: dot / 2 + 1.5), with: .color(color))
                    } else { g.fill(Path(roundedRect: box, cornerRadius: dot / 2), with: .color(k < now.begun ? color.opacity(0.65) : .secondary.opacity(0.35))) }
                }
                for l in strip.letters where left + l.x * scale > -10 && left + l.x * scale < size.width + 10 {
                    g.draw(Text(String(l.sign)).font(.callout.monospaced().weight(.semibold)).foregroundStyle(.secondary), at: CGPoint(x: left + l.x * scale, y: 29))
                }
            }
        }
        .frame(height: 38)
        .accessibilityElement().accessibilityLabel("Morse code").accessibilityValue(String(strip.letters.map(\.sign)))
        .help(name == nil ? "The Morse code in this recording. Each dot and dash lights up while you hear it." : "The name it sends in Morse code. In the recording, each dot and dash lights up while you hear it.")
    }
}

private struct MorseView: View {
    let signal: Signal
    var body: some View {
        if BandPlan.landmark(near: signal.hz)?.isNavy == true {
            let proven = signal.station != nil
            ContentUnavailableView(proven ? "This really is a navy’s transmitter" : "Checking what this is", systemImage: proven ? "lock" : "waveform.badge.magnifyingglass",
                                   description: Text(proven ? "It has the rhythm they use to reach submarines, 200 bits a second. The messages are encrypted, so only the fleet can read them."
                                                            : "Power supplies hum down here too. A navy’s transmitter gives itself away by its exact rhythm, which takes about half a minute to recognise."))
        } else if let text = signal.text {
            ScrollView { Text(text).font(.title2.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16) }.defaultScrollAnchor(.bottom)
        } else {
            ContentUnavailableView("Listening for Morse code", systemImage: "ellipsis",
                                   description: Text("Letters appear here once the sender’s speed is clear, usually after ten seconds. A new line means a pause, often because the other one begins."))
        }
    }
}

/// A text of many lines, the way a teletype printed it.
private struct LongText: View {
    let text: String
    var body: some View { ScrollView { Text(text).monospaced().textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 10) } }
}

/// What is being sent right now, next to the messages that came in whole.
private struct TeletypeView: View {
    @Environment(AppModel.self) private var model
    let signal: Signal
    @State private var chosen = "now"

    private var habit: String {
        switch BandPlan.landmark(near: signal.hz)?.teletype?.kind {
        case .navtex: "The stations take turns of ten minutes, so it may stay quiet until the next one in reach has its turn."
        case .weather: "The weather service sends nearly all the time."
        default: "Everybody within 3 kHz is read at once, each under their own frequency. Often nobody types for hours."
        }
    }

    var body: some View {
        let messages = model.currentMessages
        HStack(spacing: 0) {
            if !messages.isEmpty {
                List(selection: $chosen) {
                    Text("On the air now").tag("now")
                    ForEach(messages) { m in
                        VStack(alignment: .leading) {
                            Text(m.meaning).lineLimit(2)
                            Text(m.time, format: .dateTime.weekday().hour().minute()).font(.callout).foregroundStyle(.secondary)
                        }
                        .help(m.meaning).tag(m.id.uuidString)
                    }
                }
                .frame(width: 270)
                Divider()
            }
            if let m = messages.first(where: { $0.id.uuidString == chosen }) { LongText(text: m.text) }
            else if model.playing == .live, let text = signal.text { LongText(text: text).defaultScrollAnchor(.bottom) }
            else {
                ContentUnavailableView("Waiting for text", systemImage: "printer",
                                       description: Text("The first letters appear about ten seconds after a transmission begins. " + habit))
            }
        }
    }
}

private struct PictureView: View {
    let picture: Picture
    var body: some View {
        HStack(spacing: 20) {
            if let image = picture.image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit) }
            VStack(alignment: .leading, spacing: 8) {
                Text(picture.progress < 1 ? "Receiving a picture" : "Picture received").font(.title2.weight(.semibold))
                Text("\(picture.mode), \(picture.width) by \(picture.height) points").foregroundStyle(.secondary)
                if picture.progress < 1, let note = picture.note { HStack { ProgressView().controlSize(.small); Text(note) }; Text("The satellite sends it line by line as it flies. It is kept when the pass is over.").foregroundStyle(.secondary).frame(maxWidth: 300, alignment: .leading) }
                else if picture.progress < 1 { ProgressView(value: picture.progress).frame(width: 220) } else { Text("It is in Recordings, where you can save or share it.").foregroundStyle(.secondary) }
            }
        }
        .padding(12)
    }
}

/// The last minute of a time signal, as it came in: one column for each second, from its beginning at the top to its end.
/// Below it, what that means.
private struct ClockView: View {
    @Environment(AppModel.self) private var model
    let signal: Signal
    private var station: TimeSignal.Station { .init(hz: signal.hz) }
    private var isCoded: Bool { station == .dcf77 }
    /// Those who send no time of day are for setting a clock by. With DCF77 the minute says more.
    @AppStorage("comparesCoded") private var comparesCoded = false
    @AppStorage("comparesPlain") private var comparesPlain = true
    private var compares: Binding<Bool> { isCoded ? $comparesCoded : $comparesPlain }

    var body: some View {
        if let t = model.ticking[signal.id], !t.state.rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    if compares.wrappedValue, let r = t.state.check {
                        Text(ClockCompareView(signal: signal, state: t.state).headline(r)).font(.headline).monospacedDigit()
                    } else {
                        Text(title(t.state)).font(.headline).monospacedDigit()
                        if !compares.wrappedValue { Text(detail(t.state)).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer()
                    if Date().timeIntervalSince(t.at) > 5 { Text("Received \(ago(t.at))").foregroundStyle(.secondary) }
                    Picker("Show", selection: compares) { Text("Compare Clocks").tag(true); Text("Last Minute").tag(false) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if compares.wrappedValue { ClockCompareView(signal: signal, state: t.state) } else {
                Canvas { draw(t.state, $0, $1) }
                    .accessibilityLabel("The last minute, one column for each second").accessibilityValue(title(t.state))
                if isCoded || station == .rwm { Canvas { name(t.state, $0, $1) }.frame(height: isCoded ? 30 : 16).accessibilityHidden(true) }
                if let m = t.state.minute, isCoded { Divider(); MinuteReading(minute: m) }
                if station == .rwm { Divider(); Programme(earth: t.state.earth) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        } else { ContentUnavailableView("Listening for the seconds", systemImage: "clock", description: Text("The first ones appear after five seconds.")) }
    }

    private func title(_ s: TimeSignal.State) -> String {
        if let t = s.time { return t.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute()) }
        return s.ticks > 6 ? "It ticks once a second" : "No ticking yet"
    }
    private func detail(_ s: TimeSignal.State) -> String {
        if s.time != nil, let c = model.clock { return abs(c.ahead) < 2 ? "This Mac agrees." : "This Mac is \(Int(abs(c.ahead))) s \(c.ahead > 0 ? "ahead" : "behind")." }
        if s.ticks <= 6 { return s.heard < 60 ? "Listening for \(s.heard) s." : "Nothing regular in \(s.heard / 60) min. It may be too weak here." }
        if station == .rwm { return s.second == nil ? "Each column is one second. Waiting for the long pulse that begins a minute." : "The long pulse on the left begins the minute." }
        guard isCoded else { return "Each column is one second." }
        return s.second == nil ? "Looking for the start of a minute." : "The minute is found. The time follows when enough bits are certain."
    }

    /// Once it's known which second is which, each has its fixed place, and new ones replace those of a minute ago.
    private func draw(_ s: TimeSignal.State, _ g: GraphicsContext, _ size: CGSize) {
        let wide = size.width / 60
        for (i, row) in s.rows.enumerated() {
            let back = s.rows.count - 1 - i, column = s.second.map { ($0 - back + 120) % 60 } ?? 59 - back
            let high = size.height / CGFloat(row.count)
            for (k, v) in row.enumerated() {
                g.fill(Path(CGRect(x: CGFloat(column) * wide, y: CGFloat(k) * high, width: wide - 1, height: high + 0.5)), with: .color(.accentColor.opacity(0.06 + 0.94 * Double(v))))
            }
        }
        if let now = s.second { g.fill(Path(CGRect(x: CGFloat(now + 1) * wide - 1.5, y: 0, width: 2, height: size.height)), with: .color(.primary)) }
    }
    /// What the bits mean, below the seconds that carry them.
    private func name(_ s: TimeSignal.State, _ g: GraphicsContext, _ size: CGSize) {
        guard let now = s.second else { return }
        let wide = size.width / 60
        for (i, v) in s.odds.enumerated() {
            let column = (now - (s.odds.count - 1 - i) + 120) % 60
            guard column != 59 else { continue }
            g.draw(Text(abs(v) < 1 ? "?" : v > 0 ? "1" : "0").font(.system(size: min(11, wide * 1.1)).monospaced()).foregroundStyle(v >= 1 ? .primary : .secondary), at: CGPoint(x: (CGFloat(column) + 0.45) * wide, y: 6))
        }
        func part(_ from: Int, _ to: Int, _ text: String) {
            let x = CGFloat(from) * wide, w = CGFloat(to - from + 1) * wide
            g.fill(Path(CGRect(x: x, y: size.height - 16, width: w - 1, height: 1)), with: .color(.secondary))
            g.draw(Text(text).font(.caption).foregroundStyle(.secondary), at: CGPoint(x: x + w / 2, y: size.height - 7))
        }
        if !isCoded { part(1, 16, "Earth, tenths of a second"); part(21, 24, "more"); part(31, 34, "less"); return }
        part(1, 14, "Once the weather")
        for p in TimeSignal.parts { part(p.from, p.check ?? p.from + p.weights.count - 1, p.name == "Weekday" ? "Wkd" : p.name) }
    }
}

/// How the bits of a minute add up to a time: each one counts as much as the number above it.
private struct MinuteReading: View {
    let minute: TimeSignal.Minute

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) { row(17); row(14); row(11); row(9) }
            Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var note: String {
        let how = "Where a second says 1, the number above it counts. The last bit of a group checks it: the ones have to be even."
        switch minute.mistakes {
        case 0: return how
        case let n: return "\(n == 1 ? "One bit was" : "\(n) bits were") misheard (orange). The minutes before and after tell what \(n == 1 ? "it" : "they") should be."
        }
    }

    private func row(_ wide: CGFloat) -> some View {
        HStack(alignment: .top, spacing: wide * 0.7) { ForEach(TimeSignal.parts, id: \.name) { part($0, wide) } }.fixedSize()
    }
    private func part(_ p: TimeSignal.Part, _ wide: CGFloat) -> some View {
        let bits = p.weights.indices.map { minute.bit(p.from + $0) }, known = bits.compactMap { $0.right ?? $0.heard }
        let ones = zip(p.weights, bits).filter { ($0.1.right ?? $0.1.heard) == 1 }.map(\.0), sum = ones.reduce(0, +)
        return VStack(alignment: .leading, spacing: 2) {
            Text(p.name).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 0) {
                ForEach(p.weights.indices, id: \.self) { i in cell("\(p.weights[i])", bits[i], wide) }
                if let c = p.check { cell("✓", minute.bit(c), wide) }
            }
            Text(known.count < bits.count ? "…" : result(p, sum)).font(.headline).monospacedDigit()
            Text(known.count == bits.count && ones.count > 1 ? ones.map(String.init).joined(separator: "+") : " ").font(.system(size: 9)).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(p.name).accessibilityValue(known.count < bits.count ? "Not complete yet" : result(p, sum))
    }
    private func cell(_ weight: String, _ bit: (heard: Int?, right: Int?), _ wide: CGFloat) -> some View {
        let shown = bit.right ?? bit.heard, isWrong = bit.right != nil && bit.heard != bit.right
        return VStack(spacing: 0) {
            Text(weight).font(.system(size: min(9, wide * 0.62))).foregroundStyle(.secondary)
            Text(shown.map(String.init) ?? "·").font(.system(size: min(13, wide * 0.95), weight: shown == 1 ? .bold : .regular).monospaced())
                .foregroundStyle(isWrong ? .orange : shown == 1 ? .primary : .secondary)
        }
        .frame(width: wide).background(shown == 1 ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.clear))
    }
    private func result(_ p: TimeSignal.Part, _ sum: Int) -> String {
        var names = Calendar(identifier: .gregorian); names.locale = .current
        switch p.name {
        case "Weekday": return (1...7).contains(sum) ? names.shortWeekdaySymbols[sum % 7] : "?"
        case "Month": return (1...12).contains(sum) ? names.shortMonthSymbols[sum - 1] : "?"
        case "Year": return "20" + String(format: "%02d", sum)
        case "Day": return "\(sum)"
        default: return String(format: "%02d", sum)
        }
    }
}

/// What RWM sends when, and what its double pulses say.
struct Programme: View {
    let earth: Double?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let minute = t.date.timeIntervalSince1970.truncatingRemainder(dividingBy: 1_800) / 60, all = TimeSignal.programme
            let now = all.first { minute < Double($0.to) } ?? all[0], next = all.first { $0.from == now.to } ?? all[0]
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        HStack(spacing: 2) {
                            ForEach(all, id: \.from) { p in
                                Capsule().fill(p.from == now.from ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary)).frame(width: max(0, geo.size.width * Double(p.to - p.from) / 30 - 2), height: 6).help(p.name)
                            }
                        }
                        Rectangle().fill(.primary).frame(width: 2, height: 10).offset(x: geo.size.width * minute / 30, y: -2)
                    }
                }
                .frame(height: 8).accessibilityHidden(true)
                Text("Now, by this Mac’s clock: \(now.name.lowercased()). In \(wait(Double(now.to) - minute)): \(next.name.lowercased()).").monospacedDigit()
                Text(earth.map { $0 == 0 ? "No pulses come twice: the Earth and the atomic clocks agree to a fiftieth of a second." : String(format: "The double pulses say that the Earth is %.2f s %@ of the atomic clocks.", abs($0), $0 > 0 ? "ahead" : "behind") }
                     ?? "RWM doesn’t send the time of day, only exact seconds and minutes. Double pulses after the minute say how far the Earth has drifted from the atomic clocks.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout)
        }
    }
    private func wait(_ minutes: Double) -> String { minutes < 1 ? "\(Int(minutes * 60)) s" : "\(Int(minutes.rounded(.up))) min" }
}

private struct GuidanceView: View {
    @Environment(AppModel.self) private var model
    let guidance: Guidance, signal: Signal
    private var station: String? { signal.station }
    /// A recording in which nobody found the beacon. Then the direction is older than what is heard.
    private var isOlder: Bool { model.playing == .loop && signal.loop.map { !signal.isGuided(in: $0) } == true }

    var body: some View {
        switch guidance {
        case .bearing(let degrees, let spread, let turn):
            HStack(spacing: 20) {
                VStack(spacing: 4) {
                    CompassView(degrees: degrees).frame(width: 224, height: 224)
                    Text("\(Int((Beam.turn * 30).rounded())) times slower than in reality").font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("You are \(Compass.name(degrees)) of \(station ?? "the beacon")").font(.title2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text("\(Int(degrees.rounded()) % 360)° from magnetic north\(turn.north.isEmpty ? "" : spread < 2 ? ", give or take a degree or two" : ", but the readings scatter by \(Int(spread.rounded()))°. Buildings and hills bend the result").\(isOlder ? " Measured \(signal.guided.map { "on \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "on an earlier visit"), not in this recording." : "")")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !turn.north.isEmpty { TurnView(turn: turn, degrees: degrees) }
                    name.padding(.top, 4)
                }
                .frame(maxWidth: 460, alignment: .leading)
            }
            .padding(.horizontal, 16)
        case .landing(let side, let tones):
            VStack(spacing: 12) {
                GeometryReader { geo in
                    let w = geo.size.width, x = w / 2 + side * (w / 2 - 12)
                    ZStack(alignment: .topLeading) {
                        Capsule().fill(.quaternary).frame(height: 6).offset(y: 17)
                        Rectangle().fill(.primary).frame(width: 3, height: 40).offset(x: w / 2 - 1.5)
                        Circle().fill(Category.beacon.color).frame(width: 24, height: 24).offset(x: x - 12, y: 8)
                    }
                }
                .frame(width: 320, height: 40).accessibilityHidden(true)
                Text(abs(side) < 0.1 ? "On the runway line" : "\(abs(side) > 0.95 ? "Far to" : "To") the \(side < 0 ? "left" : "right") of the runway line").font(.title2.weight(.semibold))
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    tone("Left beam, 90 Hz", tones.x)
                    tone("Right beam, 150 Hz", tones.y)
                }
                name.frame(maxWidth: 320)
                Text("This beam guides landing aircraft to \(station.map { "the runway that identifies as \($0)" } ?? "a runway"). Left and right are as the pilot sees them.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            }
            .padding(8)
        }
    }

    /// The name the transmitter sends in Morse code every few seconds.
    @ViewBuilder private var name: some View {
        if !model.keyed.marks.isEmpty { KeysView(color: Category.beacon.color) }
        else if let station, model.playing == .live { KeysView(color: Category.beacon.color, name: station) }
        else {
            Text(model.playing == .live ? "It also sends its name in Morse code, every ten seconds or so. It appears here once it has been understood."
                 : model.lacksName ? "Its name in Morse code can’t be made out in this recording." : "Looking for its name in Morse code…")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tone(_ name: String, _ depth: Double) -> some View {
        GridRow {
            Text(name)
            ZStack(alignment: .leading) { Capsule().fill(.quaternary); Capsule().fill(Category.beacon.color).frame(width: 150 * min(1, depth / 0.4)) }.frame(width: 150, height: 8).accessibilityHidden(true)
            Text("\(Int((depth * 100).rounded())) %").monospacedDigit()
        }
    }
}

/// The beacon in the middle with its antenna turning, and where the receiver is as seen from there.
private struct CompassView: View {
    @Environment(\.accessibilityReduceMotion) private var isStill
    let degrees: Double
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: isStill)) { t in
            drawing(beam: isStill ? degrees : Beam.points(at: t.date.timeIntervalSinceReferenceDate))
        }
        .accessibilityHidden(true)
        .help("The green shape is how strong the beacon is in each direction. It turns with the antenna. The grey ring is the north signal, which leaves in all directions each time the beam passes north.")
    }

    private func drawing(beam: Double) -> some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2 - 18
            func point(_ d: Double, _ k: Double) -> CGPoint { CGPoint(x: c.x + sin(d * .pi / 180) * r * k, y: c.y - cos(d * .pi / 180) * r * k) }
            g.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.secondary), lineWidth: 1.5)
            for d in stride(from: 0.0, to: 360, by: 30) { var p = Path(); p.move(to: point(d, 0.92)); p.addLine(to: point(d, 1)); g.stroke(p, with: .color(.secondary), lineWidth: 1.5) }
            for (d, t) in [(0.0, "N"), (90, "E"), (180, "S"), (270, "W")] { g.draw(Text(t).font(.callout.weight(.semibold)), at: point(d, 1.14)) }
            func circle(_ at: CGPoint, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)) }
            let color = Category.beacon.color, you = point(degrees, 0.78), a = degrees * .pi / 180

            if let flash = Beam.flash(beam: beam) { g.stroke(circle(c, max(1, flash * r)), with: .color(.secondary.opacity(0.9 * (1 - flash))), lineWidth: 3) }
            var shape = Path()
            for d in stride(from: 0.0, to: 360, by: 4) {
                let p = point(d, 0.78 * Beam.strength(towards: d, beam: beam))
                if d == 0 { shape.move(to: p) } else { shape.addLine(to: p) }
            }
            shape.closeSubpath()
            g.fill(shape, with: .color(color.opacity(0.16))); g.stroke(shape, with: .color(color.opacity(0.6)), lineWidth: 1.5)
            var line = Path(); line.move(to: c); line.addLine(to: you)
            g.stroke(line, with: .color(color), style: .init(lineWidth: 1.5, dash: [3, 3]))

            // The antenna from above: a rod that turns, with the side that adds to the signal marked.
            var rod = Path(); rod.move(to: point(beam + 180, 0.17)); rod.addLine(to: point(beam, 0.17))
            g.stroke(rod, with: .color(.primary), style: .init(lineWidth: 5, lineCap: .round))
            g.fill(circle(point(beam, 0.17), 5), with: .color(color)); g.stroke(circle(point(beam, 0.17), 5), with: .color(.primary), lineWidth: 1.5)
            g.fill(circle(c, 4), with: .color(.primary))

            // The receiver hears most while the beam points at it.
            let heard = pow(max(0, cos((beam - degrees) * .pi / 180)), 6)
            g.fill(circle(you, 7 + 9 * heard), with: .color(color.opacity(0.3 * heard)))
            g.fill(circle(you, 7), with: .color(color))
            g.draw(Text("You").font(.callout.weight(.semibold)), at: CGPoint(x: you.x + cos(a) * 24, y: you.y + sin(a) * 18))
        }
    }
}

/// Both signals of the beacon as they arrive, while its beam turns once. How far apart their peaks are is the direction.
private struct TurnView: View {
    @Environment(\.accessibilityReduceMotion) private var isStill
    let turn: Guidance.Turn, degrees: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: isStill)) { t in
              let beam = isStill ? nil : Beam.points(at: t.date.timeIntervalSinceReferenceDate)
              Canvas { g, size in
                let left = 8.0, wide = size.width - 2 * left, high = size.height - 17, middle = high / 2
                func x(_ d: Double) -> Double { left + d / 360 * wide }
                for (d, t) in [(0.0, "N"), (90, "E"), (180, "S"), (270, "W"), (360, "N")] {
                    var p = Path(); p.move(to: CGPoint(x: x(d), y: 0)); p.addLine(to: CGPoint(x: x(d), y: high))
                    g.stroke(p, with: .color(.secondary.opacity(0.3)), lineWidth: 1)
                    g.draw(Text(t).font(.caption.weight(.semibold)).foregroundStyle(.secondary), at: CGPoint(x: x(d), y: high + 9))
                }
                var here = Path(); here.move(to: CGPoint(x: x(degrees), y: 0)); here.addLine(to: CGPoint(x: x(degrees), y: high))
                g.stroke(here, with: .color(Category.beacon.color), style: .init(lineWidth: 1.5, dash: [3, 3]))
                if let beam {
                    var now = Path(); now.move(to: CGPoint(x: x(beam), y: 0)); now.addLine(to: CGPoint(x: x(beam), y: high))
                    g.stroke(now, with: .color(.primary.opacity(0.6)), lineWidth: 1)
                }
                for (wave, color) in [(turn.north, Color.secondary), (turn.direction, Category.beacon.color)] {
                    var p = Path()
                    for (k, v) in wave.enumerated() {
                        let at = CGPoint(x: x((Double(k) + 0.5) * 360 / Double(wave.count)), y: middle - Double(max(-1.15, min(1.15, v))) * (middle - 5) / 1.15)
                        if k == 0 { p.move(to: at) } else { p.addLine(to: at) }
                    }
                    g.stroke(p, with: .color(color), style: .init(lineWidth: 2, lineJoin: .round))
                    if let beam, !wave.isEmpty {
                        let v = Double(wave[min(wave.count - 1, Int(beam / 360 * Double(wave.count)))])
                        let at = CGPoint(x: x(beam), y: middle - max(-1.15, min(1.15, v)) * (middle - 5) / 1.15)
                        g.fill(Path(ellipseIn: CGRect(x: at.x - 4, y: at.y - 4, width: 8, height: 8)), with: .color(color))
                    }
                }
              }
            }
            .frame(height: 74)
            .accessibilityElement().accessibilityLabel("The two signals during one turn of the beam")
            .accessibilityValue("The direction signal has its peak \(Int(degrees.rounded()) % 360)° after the north signal")
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 3) { key(.secondary, "North signal, with its peak when the beam points north"); key(Category.beacon.color, "Direction signal, with its peak when the beam points at you") }
                VStack(alignment: .leading, spacing: 3) { key(.secondary, "North signal"); key(Category.beacon.color, "Direction signal, peak at you") }
            }
        }
        .help("One turn of the beam takes a thirtieth of a second. The letters show where it points.")
    }
    private func key(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) { Capsule().fill(color).frame(width: 14, height: 3); Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
    }
}
