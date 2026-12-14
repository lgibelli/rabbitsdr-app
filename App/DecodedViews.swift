import SwiftUI

/// Everything read from digital modes, newest first.
struct MessagesView: View {
    @Environment(AppModel.self) private var model
    var messages: [Message]
    var waiting = "Nothing read yet"
    var detail = "The receiver visits the digital frequencies in turn. Click one to stay there."
    /// What a click on a message does, if anything.
    var pick: ((Message) -> Void)?
    @State private var selected: UUID?

    var body: some View {
        if messages.isEmpty { ContentUnavailableView(waiting, systemImage: "text.bubble", description: Text(detail)) } else {
            VStack(spacing: 0) {
                Table(messages, selection: $selected) {
                    TableColumn("Time") { m in
                        Text(m.time, format: Calendar.current.isDateInToday(m.time) ? .dateTime.hour().minute().second() : .dateTime.day().month(.abbreviated).hour().minute()).monospacedDigit().lineLimit(1)
                    }.width(min: 66, ideal: 90, max: 120)
                    TableColumn("Mode") { Text($0.kind.rawValue) }.width(60)
                    TableColumn("Frequency") { Text(String(format: "%.3f", $0.hz / 1e6)).monospacedDigit() }.width(66)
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

/// What the signal being listened to says, shown in the way that suits it. Nothing appears where there is nothing to decode.
struct DecodedPanel: View {
    @Environment(AppModel.self) private var model

    /// Whether this kind of signal has a display at all.
    static func suits(_ s: Signal, _ model: AppModel) -> Bool {
        if model.picture?.signal == s.id { return true }
        if !model.currentMessages.isEmpty || model.guidance[s.id] != nil { return true }
        let mark = BandPlan.landmark(near: s.hz)
        return s.category == .digital || s.mode == .cw || s.mode == .lrpt || mark?.isData == true || mark?.name.contains("packet") == true
    }

    var body: some View {
        if let s = model.current {
            Group {
                if let p = model.picture, p.signal == s.id { PictureView(picture: p.picture) }
                else if let g = model.guidance[s.id] { GuidanceView(guidance: g, station: s.station) }
                else if BandPlan.landmark(near: s.hz)?.isClock == true { ClockView(signal: s) }
                else if BandPlan.landmark(near: s.hz)?.teletype != nil { TeletypeView(signal: s).id(s.id) }
                else if s.mode == .cw { MorseView(signal: s) }
                else if s.mode == .lrpt { SatelliteWaitView(state: model.satellite.flatMap { $0.signal == s.id && Date().timeIntervalSince($0.at) < 30 ? $0.state : nil }) }
                else { MessagesView(messages: model.currentMessages, waiting: "Waiting for a message", detail: waiting(s)) }
            }
            .frame(height: s.mode == .lrpt ? 320 : 210).frame(maxWidth: .infinity)
        }
    }

    private func waiting(_ s: Signal) -> String {
        let name = BandPlan.landmark(near: s.hz)?.name ?? s.name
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
        let past = model.recordings.filter { $0.kind == .picture && $0.category == .satellite }
        let now = model.picture.flatMap { p in model.satellite.flatMap { $0.signal == p.signal && p.picture.progress < 1 && Date().timeIntervalSince($0.at) < 30 ? p.picture : nil } }
        if now != nil || !past.isEmpty {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    if let now, let image = now.image { tile("Receiving now", now.note ?? "", bold: true) { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit) } }
                    ForEach(past) { r in
                        Button { NSWorkspace.shared.open(model.file(r)); model.mark([r], heard: true) } label: {
                            tile(r.start.formatted(.dateTime.weekday().hour().minute()), r.text ?? "", bold: !r.heard) { Thumbnail(url: model.file(r)) }
                        }
                        .buttonStyle(.plain).help("Open the picture")
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .frame(height: 250)
            Divider()
        }
    }
    private func tile(_ title: String, _ text: String, bold: Bool, @ViewBuilder _ image: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            image().frame(maxHeight: 178, alignment: .top).frame(minWidth: 120, alignment: .leading)
            Text(title).fontWeight(bold ? .bold : .regular)
            Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: 420, alignment: .leading)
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
                                       description: Text("The first letters appear about ten seconds after a transmission begins. " + (BandPlan.landmark(near: signal.hz)?.teletype?.kind == .navtex
                                           ? "The stations take turns of ten minutes, so it may stay quiet until the next one in reach has its turn." : "The weather service sends nearly all the time.")))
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
private struct ClockView: View {
    @Environment(AppModel.self) private var model
    let signal: Signal
    private var isCoded: Bool { abs(signal.hz - 77_500) < 200 }

    var body: some View {
        if let t = model.ticking[signal.id], !t.state.rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title(t.state)).font(.headline).monospacedDigit()
                    Text(detail(t.state)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if Date().timeIntervalSince(t.at) > 5 { Text("Received \(ago(t.at))").foregroundStyle(.secondary) }
                }
                Canvas { draw(t.state, $0, $1) }
                    .accessibilityLabel("The last minute, one column for each second").accessibilityValue(title(t.state))
                if isCoded { Canvas { name(t.state, $0, $1) }.frame(height: 16).accessibilityHidden(true) }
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
        guard s.second != nil else { return }
        let wide = size.width / 60
        func part(_ from: Int, _ to: Int, _ text: String) {
            let x = CGFloat(from) * wide, w = CGFloat(to - from + 1) * wide
            g.fill(Path(CGRect(x: x, y: 0, width: w - 1, height: 1)), with: .color(.secondary))
            g.draw(Text(text).font(.caption).foregroundStyle(.secondary), at: CGPoint(x: x + w / 2, y: 9))
        }
        for (from, to, text) in [(1, 14, "Weather, warnings"), (21, 28, "Minute"), (29, 35, "Hour"), (36, 41, "Day"), (42, 44, "Wkd"), (45, 49, "Month"), (50, 58, "Year")] { part(from, to, text) }
    }
}

private struct GuidanceView: View {
    let guidance: Guidance, station: String?
    var body: some View {
        HStack(spacing: 28) {
            switch guidance {
            case .bearing(let degrees, let spread):
                Canvas { g, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2 - 18
                    func point(_ d: Double, _ k: Double) -> CGPoint { CGPoint(x: c.x + sin(d * .pi / 180) * r * k, y: c.y - cos(d * .pi / 180) * r * k) }
                    g.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.secondary), lineWidth: 1.5)
                    for d in stride(from: 0.0, to: 360, by: 30) { var p = Path(); p.move(to: point(d, 0.92)); p.addLine(to: point(d, 1)); g.stroke(p, with: .color(.secondary), lineWidth: 1.5) }
                    for (d, t) in [(0.0, "N"), (90, "E"), (180, "S"), (270, "W")] { g.draw(Text(t).font(.callout.weight(.semibold)), at: point(d, 1.14)) }
                    var line = Path(); line.move(to: c); line.addLine(to: point(degrees, 0.88))
                    g.stroke(line, with: .color(Category.beacon.color), style: .init(lineWidth: 4, lineCap: .round))
                    g.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(.primary))
                    let you = point(degrees, 0.88)
                    g.fill(Path(ellipseIn: CGRect(x: you.x - 7, y: you.y - 7, width: 14, height: 14)), with: .color(Category.beacon.color))
                }
                .frame(width: 190, height: 190).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(format: "%03.0f°", degrees.rounded().truncatingRemainder(dividingBy: 360))).font(.system(size: 52, weight: .semibold)).monospacedDigit()
                    Text("You are in this direction from \(station ?? "the beacon"), measured from magnetic north.")
                    Text(spread < 2 ? "The readings agree within a degree or two." : "The readings scatter by \(Int(spread.rounded()))°. Reflections from buildings and hills bend the result.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: 360, alignment: .leading)
            case .landing(let side):
                VStack(spacing: 14) {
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
                    Text("This beam guides landing aircraft to \(station.map { "the runway that identifies as \($0)" } ?? "a runway"). Left and right are as the pilot sees them.").foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 420)
                }
            }
        }
        .padding(8)
    }
}
