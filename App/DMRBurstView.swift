import SwiftUI

/// One DMR burst as the app received it, symbol by symbol, with its parts marked: the voice on both sides, and in the
/// middle a quarter of who calls whom.
struct DMRBurstView: View {
    let burst: DigitalVoice.Burst

    private struct Part { var symbols: Range<Int>, name: String, short: String }
    private var parts: [Part] {
        let o = burst.turnBits ? 12 : 0
        return (burst.turnBits ? [Part(symbols: 0..<12, name: "Whose turn", short: "Turn")] : []) + [
            Part(symbols: o..<o + 54, name: "Voice, 108 bits", short: "Voice"),
            Part(symbols: o + 54..<o + 58, name: "Colour code and which quarter", short: "C"),
            Part(symbols: o + 58..<o + 74, name: "A quarter of who calls whom", short: "¼"),
            Part(symbols: o + 74..<o + 78, name: "Check of C", short: "✓"),
            Part(symbols: o + 78..<o + 132, name: "Voice, 108 bits", short: "Voice"),
        ]
    }
    private static let levels: [(value: Double, bits: String)] = [(3, "01"), (1, "00"), (-1, "10"), (-3, "11")]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Canvas { g, size in draw(in: &g, size) }
                .frame(height: 150)
                .overlay(alignment: .bottom) {
                    Text("C  colour code and which quarter     ¼  a quarter of who calls whom     ✓  check of C").font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement().accessibilityLabel("One burst of the last call, symbol by symbol")
                .accessibilityValue(parts.map(\.name).joined(separator: ", "))
            Text(explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var explanation: String {
        (burst.turnBits ? "First the repeater says whose turn comes next, as it does before every burst. Then come" : "These are")
            + " 27.5 thousandths of a second of one turn: each dot is a symbol, and its height carries two bits, written on the left. The voice takes both sides. In the middle, between the colour code and its check, is a quarter of who is calling whom. The other three quarters follow in the next three bursts of this turn. The app puts them together, and mends one wrong bit in each of their rows."
    }

    private func draw(in g: inout GraphicsContext, _ size: CGSize) {
        let left = 26.0, top = 8.0, plot = 100.0, n = Double(burst.levels.count), step = (size.width - left) / n
        func x(_ i: Double) -> Double { left + i * step }
        func y(_ level: Double) -> Double { top + (3.6 - level) / 7.2 * plot }
        // The parts, shaded, with their names where they fit.
        for (k, p) in parts.enumerated() {
            let a = x(Double(p.symbols.lowerBound)), b = x(Double(p.symbols.upperBound)), voice = p.short == "Voice"
            g.fill(Path(roundedRect: CGRect(x: a + 0.5, y: top - 4, width: b - a - 1, height: plot + 8), cornerRadius: 3),
                   with: .color(voice ? .secondary.opacity(0.07) : .accentColor.opacity(k % 2 == 0 ? 0.16 : 0.1)))
            for name in [p.name, p.short] {
                let text = g.resolve(Text(name).font(.caption).foregroundStyle(.secondary))
                if text.measure(in: CGSize(width: 1_000, height: 50)).width <= b - a - 2 { g.draw(text, at: CGPoint(x: (a + b) / 2, y: top + plot + 18)); break }
            }
        }
        // The four levels and the bits each carries.
        for l in Self.levels {
            var line = Path()
            line.move(to: CGPoint(x: left, y: y(l.value))); line.addLine(to: CGPoint(x: size.width, y: y(l.value)))
            g.stroke(line, with: .color(.secondary.opacity(0.35)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            g.draw(Text(l.bits).font(.caption2.monospaced()).foregroundStyle(.secondary), at: CGPoint(x: left / 2, y: y(l.value)))
        }
        // What was measured.
        let r = max(1.2, min(2.5, step * 0.35))
        for (i, v) in burst.levels.enumerated() {
            let level = Double(v) / 20, middle = parts.first { $0.symbols.contains(i) }.map { $0.short != "Voice" } ?? false
            g.fill(Path(ellipseIn: CGRect(x: x(Double(i) + 0.5) - r, y: y(max(-3.6, min(3.6, level))) - r, width: 2 * r, height: 2 * r)),
                   with: .color(middle ? .accentColor : .primary.opacity(0.6)))
        }
    }
}
