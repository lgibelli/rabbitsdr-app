import SwiftUI

/// The strength of a time signal in the last seconds, for a display that runs along.
@MainActor final class ClockStrip {
    private(set) var points: [(time: Double, strength: Float)] = []
    private(set) var top: Float = 0
    private var signal = ""

    func add(_ b: ClockCheck.Beat, of s: String) {
        let t = b.time.timeIntervalSince1970
        if s != signal || points.last.map({ abs(t - $0.time) > 0.5 }) == true { points = []; top = 0; signal = s }
        points += b.strength.enumerated().map { (t + (Double($0.offset) + 0.5) * ClockCheck.Beat.step, $0.element) }
        if let old = points.firstIndex(where: { $0.time > t - 8 }), old > 400 { points.removeFirst(old) }
        // The scale follows slowly, so that fading can be seen.
        top = max(b.strength.sorted().dropLast().last ?? 0, top * 0.997)
    }
}

/// What a station sends and what this Mac's clock says, one above the other, and how far apart they are.
struct ClockCompareView: View {
    @Environment(AppModel.self) private var model
    let signal: Signal, state: TimeSignal.State
    private var station: Beacon? { Beacons.times.first { $0.hz.contains { abs($0 - signal.hz) < 200 } }?.beacon }
    private var name: String { station?.id ?? "The station" }
    private var falls: Bool { state.check?.falls ?? (signal.hz < 1e6) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TimelineView(.animation(minimumInterval: 1 / 30)) { t in Canvas { strip(t.date.timeIntervalSince1970, $0, $1) } }
                .frame(height: 100).accessibilityLabel("The last seconds of \(name), above those of this Mac")
            if let r = state.check {
                HStack(alignment: .top, spacing: 18) {
                    Canvas { zoom(r, $0, $1) }.frame(minWidth: 200, maxWidth: 440, maxHeight: .infinity)
                        .accessibilityLabel("One second, magnified").accessibilityValue(headline(r))
                    parts(r).frame(minWidth: 200, maxWidth: 380, alignment: .leading)
                }
            } else {
                Text(state.heard < 8 ? "Comparing takes a few seconds." : "No clear seconds at the moment, so there is nothing to compare.").foregroundStyle(.secondary)
                if name == "RWM" { Programme(earth: state.earth) }
                Spacer(minLength: 0)
            }
        }
    }

    private func milliseconds(_ s: Double) -> String { "\(Int((abs(s) * 1_000).rounded())) ms" }
    func headline(_ r: ClockCheck.Result) -> String {
        let what = r.isTenth ? "tenth of a second" : "second"
        return abs(r.late) < 0.0005 ? "\(name) and this Mac begin each \(what) together" : "\(name) begins each \(what) \(milliseconds(r.late)) \(r.late > 0 ? "after" : "before") this Mac"
    }

    // MARK: The last seconds

    private static let shown = 5.0, margin = 66.0

    private func strip(_ now: Double, _ g: GraphicsContext, _ size: CGSize) {
        let wide = size.width - Self.margin - 4, points = model.strip.points
        func x(_ t: Double) -> Double { size.width - 4 - (now - t) / Self.shown * wide }
        func row(_ title: String, _ y: Double) { g.draw(Text(title).font(.callout).foregroundStyle(.secondary), at: CGPoint(x: Self.margin - 8, y: y), anchor: .trailing) }
        row(name == "The station" ? "Station" : name, 23); row("This Mac", 64)
        var inside = g
        inside.clip(to: Path(CGRect(x: Self.margin, y: 0, width: wide + 4, height: size.height)))
        for s in stride(from: (now - Self.shown).rounded(.down), through: now, by: 1) {
            inside.fill(Path(CGRect(x: x(s) - 0.5, y: 0, width: 1, height: 84)), with: .color(.secondary.opacity(0.35)))
            inside.draw(Text(Date(timeIntervalSince1970: s), format: .dateTime.hour().minute().second()).font(.caption).foregroundStyle(.secondary).monospacedDigit(), at: CGPoint(x: x(s) + 3, y: 93), anchor: .leading)
        }
        var mac = Path(), heard = Path(), isFirst = true
        let off = falls ? 50.0 : 78, on = falls ? 78.0 : 50
        mac.move(to: CGPoint(x: Self.margin, y: off))
        for s in stride(from: (now - Self.shown).rounded(.down), through: now, by: 1) {
            for (t, y) in [(s, off), (s, on), (s + 0.1, on), (s + 0.1, off)] { mac.addLine(to: CGPoint(x: min(x(t), x(now)), y: t > now ? on : y)) }
        }
        if (now - now.rounded(.down)) > 0.1 { mac.addLine(to: CGPoint(x: x(now), y: off)) }
        inside.stroke(mac, with: .color(.primary.opacity(0.75)), style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
        guard model.strip.top > 0 else { return }
        for p in points where p.time > now - Self.shown - 0.1 {
            let at = CGPoint(x: x(p.time), y: 38 - 32 * Double(min(1.1, p.strength / model.strip.top)))
            if isFirst { heard.move(to: at); isFirst = false } else { heard.addLine(to: at) }
        }
        inside.stroke(heard, with: .color(.accentColor), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
    }

    // MARK: One second, magnified

    private func zoom(_ r: ClockCheck.Result, _ g: GraphicsContext, _ size: CGSize) {
        let to = r.from + Double(r.usual.count - 1) * ClockCheck.step, low = size.height - 20, high = 26.0
        func x(_ s: Double) -> Double { (s - r.from) / (to - r.from) * size.width }
        func curve(_ v: [Float]) -> Path {
            var p = Path()
            for (i, s) in v.enumerated() { let at = CGPoint(x: x(r.from + Double(i) * ClockCheck.step), y: low - (low - high) * Double(min(1.12, s)) * 0.88); if i == 0 { p.move(to: at) } else { p.addLine(to: at) } }
            return p
        }
        g.fill(Path(CGRect(x: 0, y: low, width: size.width, height: 0.5)), with: .color(.secondary.opacity(0.6)))
        for k in Int((r.from * 20).rounded(.up))...Int((to * 20).rounded(.down)) {
            let at = x(Double(k) / 20)
            g.fill(Path(CGRect(x: at - 0.25, y: low, width: 0.5, height: 4)), with: .color(.secondary))
            g.draw(Text(k == 0 ? "0" : "\(k * 50) ms").font(.caption).foregroundStyle(.secondary).monospacedDigit(), at: CGPoint(x: min(max(at, 14), size.width - 18), y: low + 12))
        }
        g.fill(Path(CGRect(x: min(x(0), x(r.late)), y: high - 6, width: abs(x(r.late) - x(0)), height: low - high + 6)), with: .color(.accentColor.opacity(0.12)))
        for p in r.pulses { g.stroke(curve(p), with: .color(.accentColor.opacity(0.16)), lineWidth: 1) }
        g.stroke(curve(r.usual), with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        g.fill(Path(CGRect(x: x(0) - 0.75, y: high - 8, width: 1.5, height: low - high + 8)), with: .color(.primary))
        g.fill(Path(CGRect(x: x(r.late) - 0.75, y: high - 8, width: 1.5, height: low - high + 8)), with: .color(.accentColor))
        // The names stand outside, so that they never meet.
        let after = r.late >= 0
        g.draw(Text("This Mac").font(.callout), at: CGPoint(x: x(0) + (after ? 1 : -1), y: 8), anchor: after ? .trailing : .leading)
        g.draw(Text("\(name) \(r.late >= 0 ? "+" : "−")\(milliseconds(r.late))").font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor).monospacedDigit(), at: CGPoint(x: x(r.late) + (after ? 5 : -5), y: 8), anchor: after ? .leading : .trailing)
    }

    // MARK: What it's made of

    @ViewBuilder private func parts(_ r: ClockCheck.Result) -> some View {
        let distance = station.flatMap { b in model.place?.away(b.latitude, b.longitude).distance }, way = distance.map { ClockCheck.way($0, hz: signal.hz) }
        let rest = r.late - (way ?? 0)
        VStack(alignment: .leading, spacing: 8) {
            if let distance, let way {
                part("\(milliseconds(way)) on the way", "About \(kilometres(distance < 100 ? distance : (distance / 50).rounded() * 50)) at the speed of light\(signal.hz > 3e6 ? ", up to the ionosphere and down again" : "").")
            }
            if r.isTenth {
                part("Ten pulses a second", "They all look the same now, so only the tenth of a second can be compared.")
            }
            if abs(rest) < 0.004 { part("Nothing left over", "This Mac’s clock is right, as far as this can tell.") }
            else { part("\(milliseconds(rest)) left over", "This Mac’s clock is \(rest > 0 ? "ahead" : "behind") by about that much.") }
            if let t = whole { Text(t).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.callout)
    }
    private func part(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).fontWeight(.semibold).monospacedDigit()
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    /// The seconds may fit while the minutes don't.
    private var whole: String? {
        if state.time != nil, let c = model.clock { return abs(c.ahead) < 2 ? "Date, hour and minute are the same too." : "But date, hour or minute are not the same." }
        guard let a = state.second, let b = state.macSecond else { return nil }
        let apart = (b - a + 90) % 60 - 30
        return apart == 0 ? "The minutes begin together too." : "But this Mac’s minute begins \(abs(apart)) s \(apart > 0 ? "earlier" : "later")."
    }
}
