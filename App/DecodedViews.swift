import SwiftUI

/// Everything read from digital modes, newest first.
struct MessagesView: View {
    @Environment(\.isTight) private var isTight
    var messages: [Message]
    var waiting = "Nothing read yet"
    var detail = "FT8 stations take turns of 15 seconds, FT4 stations of 7.5, WSPR stations of two minutes. What they send appears here once it is complete."
    /// What a click on a message does, if anything.
    var pick: ((Message) -> Void)?
    @State private var selected: UUID?
    @Environment(\.openURL) private var openURL

    var body: some View {
        if messages.isEmpty { ContentUnavailableView(waiting, systemImage: "text.bubble", description: Text(detail)) } else {
            VStack(spacing: 0) {
                Table(messages, selection: $selected) {
                    TableColumn("Time") { m in
                        Text(m.time, format: Calendar.current.isDateInToday(m.time) ? .dateTime.hour().minute().second() : .dateTime.day().month(.abbreviated).hour().minute()).monospacedDigit().lineLimit(1)
                    }.width(min: 66, ideal: 90, max: 120)
                    TableColumn("Mode") { Text($0.kind.rawValue) }.width(72)
                    if !isTight { TableColumn("Frequency") { Text(String(format: "%.3f", $0.hz / 1e6)).monospacedDigit() }.width(66) }
                    TableColumn("Message") { m in Text(m.line).fontWeight(.medium).lineLimit(1).help(m.text).textSelection(.enabled) }.width(min: 100)
                    TableColumn("What it means") { m in Text(m.meaning).foregroundStyle(.secondary).lineLimit(1).help(m.meaning) }.width(min: 90)
                    if !isTight { TableColumn("Strength") { m in Text(m.snr.map { "\(Int($0)) dB" } ?? "").monospacedDigit() }.width(58) }
                }
                .id(isTight)
                .contextMenu(forSelectionType: UUID.self) { ids in
                    // Each radio amateur in the message: who holds the call, and where its signals are heard.
                    let calls = messages.filter { ids.contains($0.id) }.flatMap(\.calls).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                    ForEach(calls.prefix(4), id: \.self) { c in
                        Section(c) { ForEach(CallSign.lookups(c), id: \.name) { l in Button(l.name == "QRZ.com" ? "Look Up \(c) on QRZ.com" : "Where \(c) Is Heard, on PSK Reporter") { openURL(l.url) } } }
                    }
                }
                .onChange(of: selected) { if let pick, let m = messages.first(where: { $0.id == selected }) { pick(m) } }
                .frame(minHeight: 60)
                if let m = messages.first(where: { $0.id == selected }) {
                    // Airport weather is written out group by group; other long texts are shown whole.
                    let reports = m.weather
                    if !reports.isEmpty {
                        Divider()
                        ScrollView { VStack(alignment: .leading, spacing: 24) { ForEach(Array(reports.enumerated()), id: \.offset) { AirportWeatherView(report: $0.element) } }.padding(16) }
                            .frame(minHeight: 140, idealHeight: 320, maxHeight: 460)
                    } else if m.isLong {
                        Divider()
                        LongText(text: m.text).frame(maxHeight: 150)
                    }
                }
            }
        }
    }
}

/// The newest messages around one signal, two lines each, for the narrow column beside the page.
private struct MessageLines: View {
    let messages: [Message], waiting: String
    @State private var opened: Set<UUID> = []
    private static let most = 30
    var body: some View {
        if messages.isEmpty { Text(waiting).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(messages.prefix(Self.most)) { m in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(m.time, format: Calendar.current.isDateInToday(m.time) ? .dateTime.hour().minute().second() : .dateTime.day().month(.abbreviated).hour().minute()).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.line).fontWeight(.medium).lineLimit(2).textSelection(.enabled)
                            if !m.meaning.isEmpty { Text(m.meaning).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                            if !m.weather.isEmpty {
                                Button(opened.contains(m.id) ? "Hide the Report" : "Read the Report") { opened.formSymmetricDifference([m.id]) }.buttonStyle(.link).font(.callout)
                            }
                        }
                        Spacer(minLength: 4)
                        if let v = m.snr { Text("\(Int(v)) dB").font(.callout).foregroundStyle(.secondary).monospacedDigit() }
                    }
                    .padding(.vertical, 6).help(m.text)
                    if opened.contains(m.id) { ForEach(Array(m.weather.enumerated()), id: \.offset) { AirportWeatherView(report: $0.element).padding(.bottom, 10) } }
                    Divider()
                }
                if messages.count > Self.most { Text("\(messages.count - Self.most) more are under \(messages[0].kind == .acars ? Subject.aircraft.title : Subject.data.title).").font(.callout).foregroundStyle(.secondary).padding(.top, 8) }
            }
        }
    }
}

/// What a signal says, live or in its recording, shown in the way that suits it. Nothing appears where there is nothing to decode.
struct DecodedView: View {
    @Environment(AppModel.self) private var model
    let signal: Signal

    /// Whether this kind of signal has a display at all.
    static func suits(_ s: Signal, _ model: AppModel) -> Bool {
        if model.guidance(s) != nil || isNavigation(s) { return true }
        let mark = BandPlan.landmark(near: s.hz)
        // Nothing new arrives unless somebody listens live, but what came before can still be read.
        guard isLive(s, model) else {
            return s.mode == .cw && (mark?.isNavy == true || s.text != nil && mark?.isClock != true && mark?.teletype == nil) || mark?.isClock == true && model.ticking[s.key] != nil || !model.messages(around: s).isEmpty
        }
        if model.picture?.signal == s.key || !model.messages(around: s).isEmpty { return true }
        return s.category.isData || s.mode == .cw || s.mode == .lrpt || isTyped(s) || mark?.isData == true || mark?.name.contains("packet") == true
    }
    private static func isLive(_ s: Signal, _ model: AppModel) -> Bool { model.playing == .live && model.current?.id == s.id }
    /// Where people type to each other, or somebody does it right now.
    private static func isTyped(_ s: Signal) -> Bool { BandPlan.landmark(near: s.hz)?.isTyping == true || s.text.map(Typing.isLive) == true }
    private static func isNavigation(_ s: Signal) -> Bool { s.mode == .am && s.category == .beacon && (108e6...118e6).contains(s.hz) }

    var body: some View {
        let s = signal, live = Self.isLive(s, model), mark = BandPlan.landmark(near: s.hz)
        Group {
            if live, let p = model.drawing(s) {
                VStack(alignment: .leading, spacing: 16) { PictureView(picture: p); if Self.isTyped(s), !model.messages(around: s).isEmpty || s.text.map(Typing.isLive) == true { TeletypeView(signal: s, isLive: live).id(s.id) } }
            }
            else if live, let p = model.picture, p.signal == s.key, p.picture.mode != Hell.mode { PictureView(picture: p.picture) }
            else if let g = model.guidance(s) { GuidanceView(guidance: g, signal: s, isLive: live) }
            else if Self.isNavigation(s) {
                note(live ? "Measuring your direction" : "Your direction isn’t known yet",
                     live ? "It takes a few seconds if this is a beacon and strong enough. Electronics nearby can look like one in the list, but send nothing to measure."
                          : "The app measures it while it receives the beacon, not from the recording. Press Tune In to try now. If nothing appears, it’s too weak, or not a beacon at all.")
            }
            else if mark?.isClock == true { ClockView(signal: s) }
            else if mark?.teletype != nil || Self.isTyped(s) { TeletypeView(signal: s, isLive: live).id(s.id) }
            else if s.mode == .cw { MorseView(signal: s) }
            else if s.mode == .lrpt { SatelliteWaitView(state: model.satellite.flatMap { $0.signal == s.key && Date().timeIntervalSince($0.at) < 30 ? $0.state : nil }) }
            else { MessageLines(messages: model.messages(around: s), waiting: waiting(s)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func waiting(_ s: Signal) -> String {
        let name = BandPlan.landmark(near: s.hz)?.name ?? s.name
        if name == "WSPR" { return "Stations begin with every even minute and need almost two minutes. The first result comes after one full turn." }
        if name.contains("FT8") || name.contains("FT4") { return "Stations take turns of \(name.contains("FT4") ? "7.5" : "15") seconds. The first result comes after one full turn." }
        if name == "JS8" { return "Stations take turns of 15 seconds, or 10 or 30 at other speeds. A message appears when its last frame has come, one frame a turn." }
        if name.hasPrefix("Weather maps") {
            return "A map appears here line by line, two lines a second." + (WeatherMaps.timetable?.next().map { " The next one begins at \($0.starts.formatted(date: .omitted, time: .shortened)): \($0.slot.what)." } ?? "")
        }
        if name.contains("SSTV") { return "A picture appears here as soon as somebody sends one." }
        return "Messages are short bursts. They appear here as they arrive."
    }
}

/// What is going on, where there is nothing to show yet.
private func note(_ title: String, _ text: String) -> some View {
    VStack(alignment: .leading, spacing: 3) { Text(title).fontWeight(.semibold); Text(text).foregroundStyle(.secondary) }.fixedSize(horizontal: false, vertical: true)
}

private struct SatelliteWaitView: View {
    @Environment(AppModel.self) private var model
    let state: WeatherSatellite.State?
    var body: some View {
        if let state, state.frames == 0 {
            note("A satellite is there, but too weak", "The signal is at \(Int(state.quality.rounded())) dB; a picture needs about 5. It gets stronger as the satellite climbs. An antenna outdoors with a free view of the sky helps most.")
        } else if state != nil { note("Receiving a picture", "The first lines appear in a few seconds.") }
        else {
            let next = model.passes(after: Date()).first { $0.rises > Date() }
            note("No satellite received right now", (next.map { "The next one passes from \($0.begins) to \(moment($0.sets)). " } ?? "They pass a few times a day for about ten minutes. ") + "You don’t have to wait here: the app looks for them by itself and keeps the pictures.")
        }
    }
}

/// On the page about satellites: the pass going on now, and the pictures of earlier ones.
struct SatellitePictures: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let past = model.images.filter { $0.category == .satellite }, now = model.picture?.signal == model.satellite?.signal ? model.incoming : nil
        if now != nil || !past.isEmpty { ImageGrid(past: past, now: now) } else {
            ContentUnavailableView("No pictures yet", systemImage: "cloud.sun.rain", description: Text(model.watchesSatellites ? "The app takes one by itself when a weather satellite passes high enough. An antenna outdoors with a free view of the sky helps most." : "Receiving weather pictures is switched off in the receiver’s plan."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Everything that came as a picture, whoever sent it, and the frequencies where more may come.
struct ImagesPage: View {
    enum Part: String, CaseIterable { case pictures = "Pictures", signals = "Signals" }
    @Environment(AppModel.self) private var model
    @AppStorage("imagesPart") private var part = Part.pictures

    var body: some View {
        let past = model.images, now = model.incoming
        VStack(spacing: 0) {
            PageHeader(Subject.images.title, part == .pictures ? "What radio amateurs send each other by short wave, weather maps for ships, and what weather satellites see." : "Where amateurs send pictures. Between two of them it’s often quiet for hours.", about: .sstv) {
                PartPicker(part: $part) { $0 == .pictures ? past.count : model.listed(Choice(subject: .images)).count }
            }
            Divider()
            if part == .signals { SignalsView(Choice(subject: .images)) }
            else if now != nil || !past.isEmpty { ImageGrid(past: past, now: now, saysWho: true) }
            else { ContentUnavailableView("No pictures yet", systemImage: Subject.images.symbol, description: Text(expected)).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .onAppear { if model.arriving?.kind == .picture { part = .pictures } }
    }

    private var expected: String {
        let next = model.passes(after: Date()).first { $0.rises > Date() }
        let amateurs = "Amateurs send pictures to each other by short wave, mostly on 14.230 MHz and during the day. Each takes one or two minutes. "
        // Satellites and weather maps come only while the receiver takes turns with them.
        guard model.watchesSatellites else { return amateurs + "Satellites and pictures are left out of the receiver’s plan, so the app doesn’t wait for weather satellites or weather maps." }
        return amateurs
            + (next.map { "A weather satellite sends a picture of what it flies over, and the next one passes from \($0.begins) to \(moment($0.sets)). " } ?? "Weather satellites send a picture of what they fly over, a few times a day. ")
            + (model.watchesMaps && WeatherMaps.timetable != nil ? "The app watches for both, and four times a day it receives a weather map that the German weather service sends to ships." : "The app watches for both.")
    }
}

private struct ImageGrid: View {
    @Environment(AppModel.self) private var model
    let past: [Recording], now: Picture?
    var saysWho = false
    /// The one that was clicked in the diary.
    @State private var chosen: String?

    var body: some View {
        ScrollViewReader { place in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 340), spacing: 16, alignment: .top)], alignment: .leading, spacing: 18) {
                    if let now { ArrivingTile(picture: now, height: 190) }
                    ForEach(past) { r in
                        ImageTile(recording: r, height: 190, isChosen: chosen == r.id.uuidString, says: saysWho ? megahertz(r.hz) + (r.category == .satellite ? ", weather satellite" : r.isMap ? ", weather map" : ", sent by an amateur") : nil).id(r.id.uuidString)
                    }
                }
                .padding(16)
            }
            .onAppear { if let e = model.arrive(.picture) { chosen = e.about; place.scrollTo(e.about, anchor: .center) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    @State private var read: NSImage?
    private var image: NSImage? { read ?? Self.cache.object(forKey: url as NSURL) }
    /// Takes up to half a second for a satellite picture.
    private nonisolated static func small(_ url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 800] as CFDictionary) }
    }
    var body: some View {
        Group { if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) } else { Image(systemName: "photo") } }
            .task(id: url) {
                read = Self.cache.object(forKey: url as NSURL)
                guard read == nil, let c = await Task.detached(operation: { [url] in Self.small(url) }).value, !Task.isCancelled else { return }
                let i = NSImage(cgImage: c, size: .zero)
                Self.cache.setObject(i, forKey: url as NSURL)
                read = i
            }
    }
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
            note(proven ? "This really is a navy’s transmitter" : "Checking what this is",
                 proven ? "It has the rhythm they use to reach submarines, 200 bits a second. The messages are encrypted, so only the fleet can read them."
                        : "Power supplies hum down here too. A navy’s transmitter gives itself away by its exact rhythm, which takes about half a minute to recognise.")
        } else if let text = signal.text {
            ScrollView { Text(text).font(.title3.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12) }.defaultScrollAnchor(.bottom)
                .frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
        } else {
            note("Listening for Morse code", "Letters appear here once the sender’s speed is clear, usually after ten seconds. A new line means a pause, often because the other one begins.")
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
    let signal: Signal, isLive: Bool
    @State private var chosen = "now"

    private var habit: String {
        switch BandPlan.landmark(near: signal.hz)?.teletype?.kind {
        case .navtex: "The stations take turns of ten minutes, so it may stay quiet until the next one in reach has its turn."
        case .weather: "The weather service sends nearly all the time."
        default: "Everybody within 3 kHz is read at once, each under their own frequency. Often nobody types for hours."
        }
    }

    var body: some View {
        let messages = model.messages(around: signal), shown = messages.first { $0.id.uuidString == chosen } ?? (isLive ? nil : messages.first)
        VStack(alignment: .leading, spacing: 8) {
            if !messages.isEmpty {
                Picker("Text", selection: Binding { shown?.id.uuidString ?? "now" } set: { chosen = $0 }) {
                    if isLive { Text("On the air now").tag("now"); Divider() }
                    ForEach(messages.prefix(40)) { m in Text("\(m.time.formatted(.dateTime.weekday().hour().minute())), \(m.meaning)").tag(m.id.uuidString) }
                }
                .labelsHidden()
            }
            if let shown { page(LongText(text: shown.text)) }
            else if isLive, let text = signal.text { page(LongText(text: text).defaultScrollAnchor(.bottom)) }
            else {
                note("Waiting for text", "The first letters appear about ten seconds after a transmission begins. " + habit)
            }
        }
    }
    private func page(_ text: some View) -> some View { text.frame(height: 260).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8)) }
}

private struct PictureView: View {
    let picture: Picture
    private var isMap: Bool { picture.mode == Fax.mode }
    private var isDrawn: Bool { picture.mode == Hell.mode }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let image = picture.image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 420) }
            VStack(alignment: .leading, spacing: 8) {
                Text(isMap ? picture.progress < 1 ? "Receiving a weather map" : "Weather map received" : isDrawn ? picture.progress < 1 ? "Somebody is drawing letters" : "Somebody drew letters" : picture.progress < 1 ? "Receiving a picture" : "Picture received").font(.title2.weight(.semibold))
                // While it arrives, a map is shown at half its size.
                if isDrawn { Text(Hell.mode).foregroundStyle(.secondary) }
                else if !isMap || picture.progress == 1 { Text("\(picture.mode), \(picture.width) by \(picture.height) points").foregroundStyle(.secondary) }
                if picture.progress < 1, let note = picture.note { HStack { ProgressView().controlSize(.small); Text(note) }; Text(isMap ? "Two lines a second. The map is kept when it’s complete, or when you stop." : isDrawn ? "The text comes as a picture of itself, column by column. It is kept when the sender stops." : "The satellite sends it line by line as it flies. It is kept when the pass is over.").foregroundStyle(.secondary).frame(maxWidth: 300, alignment: .leading) }
                else if picture.progress < 1 { ProgressView(value: picture.progress).frame(width: 220) } else { Text("It is under All recordings, where you can save or share it.").foregroundStyle(.secondary) }
            }
        }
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
        if let t = model.ticking[signal.key], !t.state.rows.isEmpty {
            // A recording doesn't know when each of its samples came, to the thousandth of a second.
            let comparing = compares.wrappedValue && !t.state.isRecorded
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    if t.state.isRecorded { Text("From the recording").foregroundStyle(.secondary) }
                    else { Picker("Show", selection: compares) { Text("Compare Clocks").tag(true); Text("Last Minute").tag(false) }.pickerStyle(.segmented).labelsHidden().fixedSize() }
                    Spacer()
                    Since(date: t.at) { if Date().timeIntervalSince(t.at) > 5 { Text("Received \(ago(t.at))").foregroundStyle(.secondary) } }
                }
                if comparing, let r = t.state.check {
                    Text(ClockCompareView(signal: signal, state: t.state).headline(r)).fontWeight(.semibold).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(title(t.state)).fontWeight(.semibold).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    if !comparing { Text(detail(t.state)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    if t.state.isRecorded { Text("To compare it with the clock of this Mac, press Tune In: that needs the station live.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                if comparing { ClockCompareView(signal: signal, state: t.state) } else {
                Canvas { draw(t.state, $0, $1) }.frame(height: 130)
                    .accessibilityLabel("The last minute, one column for each second").accessibilityValue(title(t.state))
                if isCoded || station == .rwm { Canvas { name(t.state, $0, $1) }.frame(height: isCoded ? 30 : 16).accessibilityHidden(true) }
                if let m = t.state.minute, isCoded { Divider(); MinuteReading(minute: m) }
                if station == .rwm { Divider(); Programme(earth: t.state.earth) }
                }
            }
        } else { note("Listening for the seconds", "The first ones appear after five seconds.") }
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
            ViewThatFits(in: .horizontal) { row(17); row(14); row(11); Flow(spacing: 10) { ForEach(TimeSignal.parts, id: \.name) { part($0, 13) } } }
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
    let guidance: Guidance, signal: Signal, isLive: Bool
    private var station: String? { signal.station }
    /// A recording in which nobody found the beacon. Then the direction is older than what is heard.
    private var isOlder: Bool { !isLive && signal.loop.map { !signal.isGuided(in: $0) } == true }

    var body: some View {
        switch guidance {
        case .bearing(let degrees, let spread, let turn):
            VStack(alignment: .leading, spacing: 10) {
                VStack(spacing: 4) {
                    CompassView(degrees: degrees).frame(width: 224, height: 224)
                    BeamLevels(degrees: degrees).frame(maxWidth: 300).padding(.top, 2)
                    Text("\(Int((Beam.turn * 30).rounded())) times slower than in reality").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 5) {
                    Text("You are \(Compass.name(degrees)) of \(station ?? "the beacon")").font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Text("\(Int(degrees.rounded()) % 360)° from magnetic north\(turn.north.isEmpty ? "" : spread < 2 ? ", give or take a degree or two" : ", but the readings scatter by \(Int(spread.rounded()))°. Buildings and hills bend the result").\(isOlder ? " Measured \(signal.guided.map { "on \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "on an earlier visit"), not in this recording." : "")")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !turn.north.isEmpty { TurnView(turn: turn, degrees: degrees) }
                    name.padding(.top, 4)
                }
                .frame(maxWidth: 520, alignment: .leading)
            }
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
                .frame(height: 40).frame(maxWidth: 420).accessibilityHidden(true)
                Text(abs(side) < 0.1 ? "On the runway line" : "\(abs(side) > 0.95 ? "Far to" : "To") the \(side < 0 ? "left" : "right") of the runway line").font(.title3.weight(.semibold))
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    tone("Left beam, 90 Hz", tones.x)
                    tone("Right beam, 150 Hz", tones.y)
                }
                name.frame(maxWidth: 320)
                Text("This beam guides landing aircraft to \(station.map { "the runway that identifies as \($0)" } ?? "a runway"). Left and right are as the pilot sees them.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// The column can be about this one while another one plays.
    private var plays: Bool { model.playing != nil && model.current?.id == signal.id }
    /// The name the transmitter sends in Morse code every few seconds.
    @ViewBuilder private var name: some View {
        if plays, !model.keyed.marks.isEmpty { KeysView(color: Category.beacon.color) }
        else if let station, isLive || !plays { KeysView(color: Category.beacon.color, name: station) }
        else {
            Text(isLive || !plays ? "It also sends its name in Morse code, every ten seconds or so. It appears here once it has been understood."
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

/// What reaches the receiver at this moment of the turn, moving with the dial: the flash of the north signal, and how strong
/// the beacon is in the receiver's direction. The time from one to the other is the bearing.
private struct BeamLevels: View {
    @Environment(\.accessibilityReduceMotion) private var isStill
    let degrees: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: isStill)) { t in
                let beam = isStill ? degrees : Beam.points(at: t.date.timeIntervalSinceReferenceDate)
                VStack(alignment: .leading, spacing: 5) {
                    row("North signal", Beam.flash(beam: beam).map { 1 - $0 } ?? 0, .secondary)
                    row("Strength at you", Beam.strength(towards: degrees, beam: beam), Category.beacon.color)
                }
            }
            Text("The north signal flashes as the beam passes north. The beacon is strongest at you \(Int(degrees.rounded()) % 360)° of the turn later, when the beam points at you: that delay is your direction.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The beacon is strongest at you \(Int(degrees.rounded()) % 360)° after the north signal")
    }
    private func row(_ name: String, _ level: Double, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.caption).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(color).frame(width: max(0, g.size.width * min(1, level)))
                }
            }
            .frame(height: 8)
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
