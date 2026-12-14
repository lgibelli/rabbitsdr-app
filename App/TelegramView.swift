import SwiftUI

/// The last message of a sensor, bit by bit: how it was sent, what each part says, and how it sounds.
struct TelegramView: View {
    @Environment(AppModel.self) private var model
    let telegram: Telegram, time: Date
    @State private var width = 0.0

    var body: some View {
        let replay = model.replay, t = replay.telegram ?? telegram
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                button("Slow Motion", slowly: true).help("\(Int(t.slowness)) times slower, so that you can follow every bit")
                button("Real Speed", slowly: false).help("The way a radio would sound")
                Since(date: time) { Text(replay.telegram == nil ? "The last message, received \(ago(time))" : replay.isSlow ? "\(Int(t.slowness)) times slower" : "As fast as it was") }.foregroundStyle(.secondary)
            }
            Text(t.explanation).fixedSize(horizontal: false, vertical: true)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: replay.telegram == nil)) { _ in
                let moment = replay.moment
                VStack(alignment: .leading, spacing: 12) {
                    strip(t, moment)
                    meanings(t, moment)
                }
            }
        }
        .padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .onDisappear { replay.stop() }
    }

    private func button(_ title: String, slowly: Bool) -> some View {
        let replay = model.replay, isOn = replay.telegram != nil && replay.isSlow == slowly
        return Button(isOn ? "Stop" : title, systemImage: isOn ? "stop.fill" : "play.fill") { if isOn { replay.stop() } else { model.play(telegram, slowly: slowly) } }
    }

    // MARK: What was received

    private static let row = 102.0, least = 13.0, widest = 24.0

    private func strip(_ t: Telegram, _ moment: Double?) -> some View {
        let shortest = zip(t.edges, t.edges.dropFirst()).map { $1 - $0 }.min() ?? 1, lines = t.lines(longest: max(200, width) / (Self.least / shortest))
        func from(_ l: Range<Int>) -> Double { l.lowerBound == 0 ? t.start : t.edges[l.lowerBound] }
        let longest = lines.map { t.edges[$0.upperBound] - from($0) }.max() ?? 1, scale = min(Self.widest / shortest, max(200, width) / longest)
        let now = moment.flatMap(t.bit)
        return Canvas { g, _ in
            for (n, l) in lines.enumerated() { draw(t, l, from: from(l), top: Double(n) * Self.row, scale: scale, moment: moment, now: now, in: &g) }
        }
        .frame(height: Double(lines.count) * Self.row - 8)
        .accessibilityElement().accessibilityLabel("The bits of the message").accessibilityValue(t.bits.map(String.init).joined(separator: " "))
    }

    private func draw(_ t: Telegram, _ line: Range<Int>, from: Double, top: Double, scale: Double, moment: Double?, now: Int?, in g: inout GraphicsContext) {
        func x(_ s: Double) -> Double { (s - from) * scale }
        let low = top + 42, high = top + 8
        for (k, p) in t.parts.enumerated() where line.contains(p.bits.lowerBound) {
            let left = x(t.edges[p.bits.lowerBound]), right = x(t.edges[p.bits.upperBound]), isNow = now.map(p.bits.contains) == true
            g.fill(Path(roundedRect: CGRect(x: left + 0.5, y: top, width: right - left - 1, height: Self.row - 12), cornerRadius: 4), with: .color(isNow ? .accentColor.opacity(0.16) : .secondary.opacity(k % 2 == 0 ? 0.14 : 0.07)))
            func write(_ s: String, _ y: Double, _ font: Font, from a: Double = left, to b: Double = right) {
                let text = g.resolve(Text(s).font(font).foregroundStyle(isNow ? Color.accentColor : .primary))
                if !s.isEmpty, text.measure(in: CGSize(width: 1_000, height: 100)).width <= b - a { g.draw(text, at: CGPoint(x: (a + b) / 2, y: y)) }
            }
            if p.isHex { for d in t.digits(p) { write(d.digit, top + 68, .callout.monospaced().weight(.semibold), from: x(t.edges[d.bits.lowerBound]), to: x(t.edges[d.bits.upperBound])) } }
            else { write(p.value, top + 68, .callout.weight(.semibold)) }
            write(p.name, top + 83, .caption)
        }
        // Where one bit ends and the next one begins.
        for i in line { g.fill(Path(CGRect(x: x(t.edges[i]) - 0.25, y: top, width: 0.5, height: 60)), with: .color(.secondary.opacity(0.5))) }
        if let now, line.contains(now) { g.fill(Path(CGRect(x: x(t.edges[now]), y: top, width: x(t.edges[now + 1]) - x(t.edges[now]), height: 60)), with: .color(.accentColor.opacity(0.25))) }

        let end = x(t.edges[line.upperBound])
        var curve = Path(), isFirst = true
        for px in stride(from: 0, through: end, by: 0.5) {
            let h = Double(max(-0.2, min(1.2, t.height(at: from + px / scale)))), p = CGPoint(x: px, y: low - (low - high) * h)
            if isFirst { curve.move(to: p); isFirst = false } else { curve.addLine(to: p) }
        }
        g.stroke(curve, with: .color(.primary), style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
        for i in line {
            g.draw(Text("\(t.bits[i])").font(.caption.monospaced().weight(i == now ? .bold : .regular)).foregroundStyle(i == now ? Color.accentColor : .primary), at: CGPoint(x: (x(t.edges[i]) + x(t.edges[i + 1])) / 2, y: top + 53))
        }
        if let moment, moment >= from, moment < t.edges[line.upperBound] { g.fill(Path(CGRect(x: x(moment) - 0.75, y: top, width: 1.5, height: 60)), with: .color(.accentColor)) }
    }

    // MARK: What it says

    private func meanings(_ t: Telegram, _ moment: Double?) -> some View {
        let now = moment.flatMap(t.bit)
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 5) {
            if let opening = t.opening {
                GridRow { Text("Beginning"); Text(""); Text(opening).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            ForEach(Array(t.parts.enumerated()), id: \.offset) { _, p in
                GridRow {
                    Text(p.name).fixedSize().foregroundStyle(now.map(p.bits.contains) == true ? Color.accentColor : .primary)
                    Text(p.isHex ? t.digits(p).map(\.digit).joined() : String(t.number(p))).monospaced().fixedSize().textSelection(.enabled)
                    Text(p.how).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.callout)
    }
}
