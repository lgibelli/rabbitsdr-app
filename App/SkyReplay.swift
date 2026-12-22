import SwiftUI

/// Shows the sky of the last hour, day, week or month again, from the points the plane archive kept, as fast as chosen.
@MainActor @Observable
final class SkyReplay {
    enum Span: String, CaseIterable, Identifiable {
        case hour = "1 h", day = "24 h", week = "7 days", month = "1 month"
        var id: Self { self }
        var seconds: Double { switch self { case .hour: 3_600; case .day: 86_400; case .week: 7 * 86_400; case .month: 30 * 86_400 } }
        var words: String { switch self { case .hour: "hour"; case .day: "24 hours"; case .week: "7 days"; case .month: "month" } }
    }
    static let speeds = [1, 2, 10, 20]
    /// Where nothing was heard for longer than this, the replay goes on to the next plane.
    static let gap = 5

    let archive: PlaneArchive
    private let here: Globe?
    private(set) var span: Span
    var speed: Int
    private(set) var start: Date
    private(set) var end: Date
    private(set) var clock: Date
    private(set) var isPlaying = false
    /// The planes at the moment shown.
    private(set) var crafts: [Craft] = []
    /// How many planes were heard in each minute. Empty until the days have been read.
    private(set) var minutes: [UInt8] = []
    private(set) var isReading = true
    /// Two corners around everywhere a plane was, so that the map needn't move while the replay plays.
    private(set) var area: [(Double, Double)]?
    /// How long the last jump over silence was, and when it happened, for a moment's note.
    private(set) var skipped: (seconds: Double, at: Date)?

    @ObservationIgnored private var days: [Int: [PlaneLog.Fix]] = [:]
    @ObservationIgnored private var used: [Int] = []
    @ObservationIgnored private var loading: Set<Int> = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var ticked = 0.0
    @ObservationIgnored private var reading = 0

    init(archive: PlaneArchive, here: Globe?, span: Span, speed: Int) {
        self.archive = archive; self.here = here; self.span = span; self.speed = speed
        let now = Date()
        end = now; start = now.addingTimeInterval(-span.seconds); clock = now.addingTimeInterval(-span.seconds)
        choose(span)
    }

    var isEmpty: Bool { !isReading && !minutes.contains { $0 > 0 } }

    /// Starts again over another span, up to now.
    func choose(_ s: Span) {
        span = s; end = Date(); start = end.addingTimeInterval(-s.seconds); clock = start
        minutes = []; area = nil; isReading = true; skipped = nil; crafts = []
        days = days.filter { $0.key < PlaneLog.day(end) }; used = used.filter { days[$0] != nil }
        reading += 1
        let token = reading, archive = archive, from = start, to = end, count = Int((s.seconds / 60).rounded(.up))
        Task.detached(priority: .userInitiated) {
            var bars = [UInt8](repeating: 0, count: count), box: (Double, Double, Double, Double)?
            for d in PlaneLog.day(from)...PlaneLog.day(to) {
                let fixes = archive.fixes(day: d)
                PlaneLog.count(fixes, from: from, into: &bars)
                for f in fixes where f.time >= from && f.time <= to {
                    guard let y = f.latitude, let x = f.longitude else { continue }
                    box = box.map { (min($0.0, y), min($0.1, x), max($0.2, y), max($0.3, x)) } ?? (y, x, y, x)
                }
            }
            let found = bars, corners = box
            await MainActor.run {
                guard token == self.reading else { return }
                self.minutes = found; self.isReading = false
                self.area = corners.map { [($0.0, $0.1), ($0.2, $0.3)] }
                self.play()
            }
        }
    }

    // MARK: Playing

    func play() {
        if clock >= end.addingTimeInterval(-1) { clock = start }
        isPlaying = true; ticked = CACurrentMediaTime()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated { if let self { self.tick() } else { t.invalidate() } }
        }
        skipSilence()
        update()
    }
    func pause() { isPlaying = false; timer?.invalidate(); timer = nil }
    func toggle() { if isPlaying { pause() } else { play() } }

    /// Goes to a moment, as a share of the span.
    func seek(_ share: Double) {
        clock = start.addingTimeInterval(max(0, min(1, share)) * span.seconds)
        skipped = nil
        update()
    }
    var share: Double { clock.timeIntervalSince(start) / span.seconds }

    private func tick() {
        let now = CACurrentMediaTime(), step = min(1, now - ticked) * Double(speed)
        ticked = now
        clock = min(end, clock.addingTimeInterval(step))
        skipSilence()
        if clock >= end { pause() }
        update()
    }

    /// Where nothing was heard for five minutes, it goes on to the next minute in which something was.
    private func skipSilence() {
        guard !minutes.isEmpty else { return }
        let m = Int(clock.timeIntervalSince(start) / 60)
        guard m >= 0, m < minutes.count, minutes[max(0, m - Self.gap + 1)...m].allSatisfy({ $0 == 0 }) else { return }
        guard let next = minutes.indices.first(where: { $0 > m && minutes[$0] > 0 }) else { clock = end; return }
        guard next - m > 1 else { return }
        let to = start.addingTimeInterval(Double(next) * 60)
        skipped = (to.timeIntervalSince(clock), Date())
        clock = to
    }

    // MARK: The planes at the moment

    private func update() {
        let from = clock.addingTimeInterval(-AppModel.planesKept), to = clock.addingTimeInterval(PlaneLog.heard)
        let wanted = Array(PlaneLog.day(from)...PlaneLog.day(to))
        for d in wanted where days[d] == nil { load(d) }
        let fixes = wanted.count == 1 ? days[wanted[0]] ?? [] : wanted.flatMap { days[$0] ?? [] }
        crafts = PlaneLog.sky(at: clock, from: fixes, here: here)
    }
    /// Reads a day in the background and keeps the last four read.
    private func load(_ d: Int) {
        guard !loading.contains(d) else { return }
        loading.insert(d)
        let archive = archive
        Task.detached(priority: .userInitiated) {
            let fixes = archive.fixes(day: d)
            await MainActor.run {
                self.loading.remove(d)
                self.days[d] = fixes; self.used.removeAll { $0 == d }; self.used.append(d)
                while self.used.count > 4 { self.days[self.used.removeFirst()] = nil }
                self.update()
            }
        }
    }
}

/// Live, or the replay with its span, speed and the bars of what was heard when.
struct SkyReplayBar: View {
    @Environment(AppModel.self) private var model
    @Binding var replay: SkyReplay?
    @AppStorage("replaySpan") private var span = SkyReplay.Span.day
    @AppStorage("replaySpeed") private var speed = 10
    @State private var explains = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) { controls(menus: false); controls(menus: true) }
            if let r = replay { Strip(replay: r) }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func controls(menus: Bool) -> some View {
        HStack(spacing: 12) {
            Picker("Show", selection: Binding(get: { replay != nil }, set: { on in
                replay?.pause()
                replay = on ? SkyReplay(archive: model.planeArchive, here: model.harbour, span: span, speed: speed) : nil
            })) { Text("Live").tag(false); Text("Replay").tag(true) }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Live shows the planes heard in the last hour. Replay shows them again as they flew.")
            if let r = replay {
                choices("Replay the last", Binding(get: { r.span }, set: { span = $0; r.choose($0) }), SkyReplay.Span.allCases, menus) { Text($0.rawValue) }
                    .help("How far back the replay begins")
                Button(r.isPlaying ? "Pause" : "Play", systemImage: r.isPlaying ? "pause.fill" : "play.fill") { r.toggle() }
                    .labelStyle(.iconOnly).frame(width: 18).disabled(r.isEmpty)
                choices("Speed", Binding(get: { r.speed }, set: { speed = $0; r.speed = $0 }), SkyReplay.speeds, menus) { Text("\($0)×") }
                    .help("How many seconds of the past go by in a second")
                Spacer(minLength: 0)
            } else {
                Text("Planes heard in the last hour. Grey ones haven’t sent anything for five minutes.").foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
            }
            Button("How the Replay Works", systemImage: "info.circle") { explains.toggle() }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .popover(isPresented: $explains, arrowEdge: .bottom) { explanation }
        }
    }

    private func choices<T: Hashable>(_ title: String, _ value: Binding<T>, _ all: [T], _ menus: Bool, label: @escaping (T) -> Text) -> some View {
        Picker(title, selection: value) { ForEach(all, id: \.self) { label($0).tag($0) } }
            .labelsHidden().fixedSize()
            .modify { if menus { $0.pickerStyle(.menu) } else { $0.pickerStyle(.segmented) } }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How the replay works").font(.headline)
            Text("While the receiver takes planes, RabbitSDR writes down where each one is: every 30 seconds while it flies straight on, every 8 while it turns, climbs or descends. That is kept for a month, on this Mac only. A plane needs 36 bytes for each point, so even a busy month fits in some hundred megabytes.")
            Text("The replay draws each plane on the straight line between two points, which is where it flew. At 10×, ten seconds of the past go by in a second.")
            Text("The bars show how many planes were heard in each minute. Where there are none, the receiver was doing something else or nobody flew within reach, and the replay jumps to the next plane.")
            Text("As in Live, a plane is grey once it hasn’t sent anything for five minutes. That is usually because it has gone below the horizon, as seen from your antenna.")
        }
        .fixedSize(horizontal: false, vertical: true).frame(width: 340).padding(14)
    }

    /// What was heard when, with where the replay is. A click or a drag goes elsewhere.
    private struct Strip: View {
        let replay: SkyReplay

        var body: some View {
            VStack(spacing: 3) {
                GeometryReader { geo in
                    Canvas { g, size in
                        let bars = replay.minutes, played = replay.share * size.width
                        if !bars.isEmpty {
                            // One column for each point of width, as high as the busiest minute in it.
                            let top = Double(max(1, bars.max() ?? 1)), w = max(1, Int(size.width))
                            for col in 0..<w {
                                let a = col * bars.count / w, b = max(a + 1, (col + 1) * bars.count / w)
                                let most = bars[a..<min(b, bars.count)].max() ?? 0
                                guard most > 0 else { continue }
                                let h = max(2, (Double(most) / top).squareRoot() * (size.height - 2))
                                let rect = CGRect(x: Double(col), y: size.height - h, width: 1, height: h)
                                g.fill(Path(rect), with: .color(Double(col) < played ? .accentColor : .secondary.opacity(0.5)))
                            }
                        }
                        g.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(.secondary.opacity(0.4)))
                        g.fill(Path(roundedRect: CGRect(x: played - 1, y: 0, width: 2, height: size.height), cornerRadius: 1), with: .color(.primary))
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { replay.seek($0.location.x / max(1, geo.size.width)) })
                }
                .frame(height: 26)
                .overlay { if replay.isReading { ProgressView().controlSize(.small) } }
                HStack(alignment: .firstTextBaseline) {
                    Text(clock(replay.start)).foregroundStyle(.secondary)
                    Spacer()
                    Text(replay.clock.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().second())).monospacedDigit()
                    if let s = replay.skipped, Date().timeIntervalSince(s.at) < 4 { Text("skipped \(Self.length(s.seconds)) in which nothing was heard").foregroundStyle(.secondary) }
                    Spacer()
                    Text(clock(replay.end)).foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            .accessibilityElement()
            .accessibilityLabel("Replay")
            .accessibilityValue(replay.clock.formatted(date: .abbreviated, time: .standard))
            .accessibilityAdjustableAction { d in replay.seek(replay.share + (d == .increment ? 0.02 : -0.02)) }
        }
        static func length(_ s: Double) -> String {
            let m = Int(s / 60)
            return m < 60 ? "\(max(1, m)) min" : m < 1_440 ? "\(m / 60) h \(m % 60) min" : "\(m / 1_440) d \(m % 1_440 / 60) h"
        }
    }
}

private extension View {
    func modify(@ViewBuilder _ change: (Self) -> some View) -> some View { change(self) }
}
