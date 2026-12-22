import SwiftUI

/// How the status at the top of the window looks. Plain is the default; the other two are the displays of radios of the
/// nineties, for whoever likes those. All three show the same: what the receiver does, where, and how strong it is.
enum StatusSkin: String, CaseIterable, Identifiable {
    case plain, amber, glow
    var id: String { rawValue }
    var title: String { switch self { case .plain: "Plain"; case .amber: "Amber display"; case .glow: "Glowing display" } }
}

/// The plain one: what the receiver does, with the frequency in segments and a signal meter beside it.
struct PlainStatus: View {
    @Environment(AppModel.self) private var model
    /// Fewer words, where the toolbar has no room for more.
    var isShort = false
    var body: some View {
        HStack(spacing: 8) {
            ReceiverModeBadge(mode: model.mode, showsTuned: false)
            HStack(alignment: .bottom, spacing: 3) {
                SegmentDigits(text: Dial.text(model.dial), height: 15)
                Text(model.playing == .live ? "MHz \(model.current.map { $0.isDABStation ? "DAB+" : $0.mode.title } ?? "")" : "MHz")
                    .font(.caption).foregroundStyle(.secondary).fixedSize()
            }
            SignalBars(snr: model.meter, width: 3, height: 12)
            Text(model.modeDetail).lineLimit(1).monospacedDigit().frame(width: isShort ? 220 : 290, alignment: .leading)
        }
        .padding(.horizontal, 6)
    }
}

/// Like the display of a radio of the nineties: lights for what it does and how it's heard, the frequency in segments, a
/// signal meter and a line of dots. Amber like a backlit liquid-crystal display, or glowing green like a fluorescent one.
struct RadioDisplay: View {
    enum Look { case amber, glow }
    let look: Look
    var isShort = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let amber = look == .amber
        let ink = amber ? Color(red: 0.12, green: 0.08, blue: 0.02) : Color(red: 0.49, green: 0.98, blue: 0.88)
        let glass = amber ? Color(red: 0.93, green: 0.68, blue: 0.28) : Color(red: 0.03, green: 0.035, blue: 0.04)
        let lights = model.lights
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                lightRow(["SCAN", "BUSY", "STOP"], lights, ink)
                lightRow(["AM", "FM", "SSB", "DATA"], lights, ink)
            }
            HStack(alignment: .bottom, spacing: 2) {
                SegmentDigits(text: Dial.text(model.dial), height: 20, ink: ink, ghost: amber ? 0.1 : 0.08)
                Text("MHz").font(Self.small).foregroundStyle(ink).padding(.bottom, -1)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    ForEach(Array(["S1", "3", "5", "7", "9", "+20", "+40"].enumerated()), id: \.offset) { i, s in
                        if i > 0 { Spacer(minLength: 0) }
                        Text(s)
                    }
                }
                .font(.system(size: 9, weight: .semibold).width(.condensed)).foregroundStyle(ink).frame(width: 88)
                SignalBars(snr: model.meter, width: 4, height: 8, rising: false, ink: ink, hot: amber ? ink : Color(red: 1, green: 0.69, blue: 0.36))
            }
            Rectangle().fill(ink.opacity(0.15)).frame(width: 1).padding(.vertical, 5)
            DotMatrixText(text: model.displayText, columns: isShort ? 15 : 18, ink: ink)
        }
        .shadow(color: amber ? .clear : ink.opacity(0.6), radius: amber ? 0 : 2.5)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(glass.shadow(.inner(color: .black.opacity(0.5), radius: 2, y: 1)), in: .rect(cornerRadius: 6))
        .padding(3)
        .background(Color(white: amber ? 0.17 : 0.09), in: .rect(cornerRadius: 9))
        .accessibilityElement().accessibilityLabel(model.modeDetail)
    }

    private static let small = Font.system(size: 11, weight: .semibold).width(.condensed)
    private func lightRow(_ names: [String], _ lit: Set<String>, _ ink: Color) -> some View {
        HStack(spacing: 6) {
            ForEach(names, id: \.self) { Text($0).foregroundStyle(lit.contains($0) ? ink : ink.opacity(0.1)) }
        }
        .font(Self.small).kerning(0.4)
    }
}

/// Digits of seven segments, slanted, with the unlit segments faintly there as on a liquid-crystal display.
struct SegmentDigits: View {
    let text: String
    var height: CGFloat = 20
    /// Nil draws in the foreground style.
    var ink: Color? = nil
    var ghost = 0.08

    var body: some View {
        let unit = height / 23, digit = 16 * unit, dot = max(3, height * 0.16), gap = max(1, (height / 14).rounded())
        let chars = Array(text)
        let width = chars.reduce(0) { $0 + ($1 == "." ? dot : digit) } + gap * CGFloat(max(0, chars.count - 1))
        Canvas { context, _ in
            func paint(_ path: Path, _ on: Bool) {
                var c = context
                c.opacity = on ? 1 : ghost
                c.fill(path, with: ink.map { .color($0) } ?? .foreground)
            }
            var x: CGFloat = 0
            for ch in chars {
                if ch == "." {
                    paint(Path(CGRect(x: x, y: 20.1 * unit, width: 2 * unit, height: 2 * unit)), true)
                    x += dot + gap
                    continue
                }
                let lit = Self.lit[ch] ?? ""
                for (name, points) in Self.segments {
                    var p = Path()
                    p.addLines(points.map { CGPoint(x: x + ($0.x - 0.14 * $0.y + 3.1) * unit, y: ($0.y + 0.5) * unit) })
                    p.closeSubpath()
                    paint(p, lit.contains(name))
                }
                x += digit + gap
            }
        }
        .frame(width: width, height: height)
        .accessibilityElement()
        .accessibilityLabel(text.contains("-") ? "No frequency" : "\(text.trimmingCharacters(in: .whitespaces)) megahertz")
    }

    private static let lit: [Character: String] = ["0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd",
                                                    "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg", "-": "g", " ": ""]
    /// In a box 12 wide and 22 high, before slanting.
    private static let segments: [(Character, [CGPoint])] = [
        ("a", [.init(x: 1.8, y: 1.5), .init(x: 2.8, y: 0.5), .init(x: 9.2, y: 0.5), .init(x: 10.2, y: 1.5), .init(x: 9.2, y: 2.5), .init(x: 2.8, y: 2.5)]),
        ("b", [.init(x: 11, y: 2.2), .init(x: 12, y: 3.2), .init(x: 12, y: 9.3), .init(x: 11, y: 10.3), .init(x: 10, y: 9.3), .init(x: 10, y: 3.2)]),
        ("c", [.init(x: 11, y: 11.7), .init(x: 12, y: 12.7), .init(x: 12, y: 18.8), .init(x: 11, y: 19.8), .init(x: 10, y: 18.8), .init(x: 10, y: 12.7)]),
        ("d", [.init(x: 1.8, y: 20.5), .init(x: 2.8, y: 19.5), .init(x: 9.2, y: 19.5), .init(x: 10.2, y: 20.5), .init(x: 9.2, y: 21.5), .init(x: 2.8, y: 21.5)]),
        ("e", [.init(x: 1, y: 11.7), .init(x: 2, y: 12.7), .init(x: 2, y: 18.8), .init(x: 1, y: 19.8), .init(x: 0, y: 18.8), .init(x: 0, y: 12.7)]),
        ("f", [.init(x: 1, y: 2.2), .init(x: 2, y: 3.2), .init(x: 2, y: 9.3), .init(x: 1, y: 10.3), .init(x: 0, y: 9.3), .init(x: 0, y: 3.2)]),
        ("g", [.init(x: 1.8, y: 11), .init(x: 2.8, y: 10), .init(x: 9.2, y: 10), .init(x: 10.2, y: 11), .init(x: 9.2, y: 12), .init(x: 2.8, y: 12)]),
    ]
}

/// How strong what the receiver hears is: a bar for every 3 dB above the noise, like the S-meter of a radio. Past the
/// ninth bar, as past S9, the bars change colour. Nil while nothing is measured.
struct SignalBars: View {
    let snr: Float?
    var count = 15, width: CGFloat = 3, height: CGFloat = 12, rising = true
    var ink: Color? = nil, hot: Color = .orange

    var body: some View {
        let lit = snr.map { max(0, min(count, Int(($0 / 3).rounded()))) } ?? 0
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                Rectangle().fill(style(i, lit))
                    .frame(width: width, height: rising ? (height * (0.35 + 0.65 * CGFloat(i) / CGFloat(count - 1))).rounded() : height)
            }
        }
        .accessibilityElement().accessibilityLabel("Signal")
        .accessibilityValue(snr.map { "\(max(0, Int($0.rounded()))) decibels above the noise" } ?? "Nothing measured")
    }

    private func style(_ i: Int, _ lit: Int) -> AnyShapeStyle {
        if i < lit { return i >= 9 ? AnyShapeStyle(hot) : ink.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary) }
        return ink.map { AnyShapeStyle($0.opacity(0.1)) } ?? AnyShapeStyle(.quaternary)
    }
}

/// A line of letters of 5 by 7 dots, as on the display of a radio. Capitals only, without accents; what doesn't fit is cut.
struct DotMatrixText: View {
    let text: String
    var pitch: CGFloat = 2
    var columns = 18
    let ink: Color

    var body: some View {
        let chars = Array(Self.fold(text).prefix(columns))
        Canvas { context, _ in
            let dot = pitch * 0.8
            for (i, ch) in chars.enumerated() {
                guard let rows = Self.glyphs[ch] else { continue }
                for (r, bits) in rows.enumerated() {
                    for c in 0..<5 where bits & (0x10 >> c) != 0 {
                        context.fill(Path(CGRect(x: CGFloat(i * 6 + c) * pitch, y: CGFloat(r) * pitch, width: dot, height: dot)), with: .color(ink))
                    }
                }
            }
        }
        .frame(width: CGFloat(columns * 6 - 1) * pitch, height: 7 * pitch)
        .accessibilityHidden(true)
    }

    static func fold(_ s: String) -> String {
        s.replacingOccurrences(of: "’", with: "'").folding(options: .diacriticInsensitive, locale: nil).uppercased()
    }

    /// Each row of a letter, its five dots as the lowest five bits, the leftmost the highest.
    static let glyphs: [Character: [UInt8]] = [
        "A": [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11], "B": [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E],
        "C": [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E], "D": [0x1E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x1E],
        "E": [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F], "F": [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10],
        "G": [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F], "H": [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        "I": [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E], "J": [0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C],
        "K": [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11], "L": [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F],
        "M": [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11], "N": [0x11, 0x11, 0x19, 0x15, 0x13, 0x11, 0x11],
        "O": [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E], "P": [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10],
        "Q": [0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D], "R": [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11],
        "S": [0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E], "T": [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        "U": [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E], "V": [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04],
        "W": [0x11, 0x11, 0x11, 0x15, 0x15, 0x15, 0x0A], "X": [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11],
        "Y": [0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04], "Z": [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F],
        "0": [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E], "1": [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E],
        "2": [0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F], "3": [0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E],
        "4": [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02], "5": [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E],
        "6": [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E], "7": [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08],
        "8": [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E], "9": [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C],
        ".": [0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C], ",": [0x00, 0x00, 0x00, 0x00, 0x0C, 0x04, 0x08],
        ":": [0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00], "-": [0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00],
        "+": [0x00, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00], "/": [0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x00],
        "%": [0x18, 0x19, 0x02, 0x04, 0x08, 0x13, 0x03], "\'": [0x0C, 0x04, 0x08, 0x00, 0x00, 0x00, 0x00],
        "(": [0x02, 0x04, 0x08, 0x08, 0x08, 0x04, 0x02], ")": [0x08, 0x04, 0x02, 0x02, 0x02, 0x04, 0x08],
        "?": [0x0E, 0x11, 0x01, 0x02, 0x04, 0x00, 0x04], "&": [0x0C, 0x12, 0x14, 0x08, 0x15, 0x12, 0x0D],
        "°": [0x0C, 0x12, 0x12, 0x0C, 0x00, 0x00, 0x00]
    ]
}
