import SwiftUI

/// Phone masts around here: what arrives in the bands phones use, drawn as received, with the carriers marked.
struct MastsPage: View {
    @Environment(AppModel.self) private var model
    @State private var chosen: Masts.Carrier.ID?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(Subject.masts.title, "The towers phones talk to, seen by the shape of what they send.", about: .masts)
            Divider()
            ReceiverBar(job: .masts)
            if !model.canHear(.masts) {
                ContentUnavailableView("Phone masts need an RTL-SDR", systemImage: Job.masts.symbol,
                                       description: Text("They send between 700 and 1500 MHz, and the Airspy HF+ stops at 260 MHz. With an RTL-SDR you see here what each band holds."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.masts.isEmpty {
                ContentUnavailableView(model.doing == .masts ? "Measuring the first band" : "Not measured yet", systemImage: Job.masts.symbol,
                                       description: Text("Once an hour the receiver steps through the bands phones use, about 40 seconds in all. Stay Here measures them again and again, for example while you try another place for the antenna."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        ForEach(model.masts) { SweepView(sweep: $0, chosen: $chosen) }
                        note
                    }
                    .padding(16)
                }
            }
        }
    }

    private var note: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Which network or which mast a carrier belongs to isn’t read: the ways to read it are patented until the end of 2028, and the app leaves out what is patented.")
            Link("How LTE says who it is, and how to read it with another program", destination: URL(string: "https://rabbitsdr.com/lte/")!)
        }
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

}

/// One measured range: the level at each frequency, the bands in it, and the carriers found.
private struct SweepView: View {
    let sweep: Masts.Sweep
    @Binding var chosen: Masts.Carrier.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(sweep.bands.map(\.name).map { String($0.prefix { $0 != "," }) }.joined(separator: " and ")).font(.headline)
                Spacer()
                Text("Measured at \(sweep.time.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                Canvas { g, size in draw(g, size) }
                    .contentShape(Rectangle())
                    .onTapGesture { p in
                        let hz = sweep.start + Double(p.x / size(geo).width) * (sweep.end - sweep.start)
                        chosen = sweep.carriers.first { $0.low <= hz && hz <= $0.high }?.id
                    }
            }
            .frame(height: 170)
            .accessibilityElement()
            .accessibilityLabel("What arrives between \(Int(sweep.start / 1e6)) and \(Int(sweep.end / 1e6)) MHz")
            .accessibilityValue(sweep.carriers.map { "\($0.name) at \(Int(($0.centre / 1e6).rounded())) MHz, \(Int($0.level)) dB" }.joined(separator: "; "))
            if sweep.carriers.isEmpty {
                Text("No carrier stands out of the noise here.").font(.callout).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
                    ForEach(sweep.carriers) { c in
                        GridRow {
                            Text("\(String(format: "%.1f", c.centre / 1e6)) MHz").monospacedDigit().gridColumnAlignment(.trailing)
                            Text(c.name).fontWeight(.semibold).foregroundStyle(c.kind.color)
                            Text(c.about).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(Int(c.level.rounded())) dB").monospacedDigit().gridColumnAlignment(.trailing).help("How far it stands above the noise")
                        }
                        .padding(.vertical, 3)
                        .background(c.id == chosen ? c.kind.color.opacity(0.15) : .clear)
                        .contentShape(Rectangle())
                        .onTapGesture { chosen = chosen == c.id ? nil : c.id }
                    }
                }
                .font(.callout)
            }
        }
    }
    private func size(_ geo: GeometryProxy) -> CGSize { geo.size }

    private func draw(_ g: GraphicsContext, _ size: CGSize) {
        // Below, the frequencies; above, a line for the names of the bands and one for the names of the carriers.
        let axis = 16.0, h = size.height - axis, room = 32.0, top = Double(max(30, sweep.levels.max() ?? 0))
        func x(_ hz: Double) -> Double { (hz - sweep.start) / (sweep.end - sweep.start) * size.width }
        func y(_ dB: Float) -> Double { h - max(0, min(1, Double(dB) / top)) * (h - room) }
        // The bands, behind everything.
        for b in sweep.bands {
            let r = CGRect(x: x(b.range.lowerBound), y: 0, width: x(b.range.upperBound) - x(b.range.lowerBound), height: h)
            g.fill(Path(r), with: .color(.secondary.opacity(0.08)))
            g.draw(Text("Band \(b.number)").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: r.minX + 4, y: 2), anchor: .topLeading)
        }
        // The carriers found.
        for c in sweep.carriers {
            let r = CGRect(x: x(c.low), y: y(c.level), width: max(2, x(c.high) - x(c.low)), height: h - y(c.level))
            g.fill(Path(r), with: .color(c.kind.color.opacity(c.id == chosen ? 0.45 : 0.22)))
            if c.id == chosen { g.stroke(Path(r), with: .color(c.kind.color), lineWidth: 1.5) }
            let label = Text(c.kind == .lte ? "\(c.name) · \(Masts.megahertz(c.channel ?? 0)) MHz" : c.name).font(.caption2.weight(.semibold)).foregroundStyle(c.kind.color)
            let fits = g.resolve(label).measure(in: size)
            if fits.width < r.width + 30 { g.draw(label, at: CGPoint(x: r.midX, y: r.minY - 2), anchor: .bottom) }
        }
        // What arrived, bin by bin.
        var line = Path()
        for (i, v) in sweep.levels.enumerated() {
            let p = CGPoint(x: x(sweep.hz(Double(i))), y: y(v))
            if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
        }
        g.stroke(line, with: .color(.primary.opacity(0.75)), lineWidth: 1)
        g.fill(Path(CGRect(x: 0, y: h, width: size.width, height: 1)), with: .color(.secondary.opacity(0.5)))
        // A mark every 10 MHz.
        var mark = (sweep.start / 10e6).rounded(.up) * 10e6
        while mark <= sweep.end {
            g.fill(Path(CGRect(x: x(mark), y: h, width: 1, height: 4)), with: .color(.secondary))
            g.draw(Text("\(Int(mark / 1e6))").font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: x(mark), y: h + 4), anchor: .top)
            mark += 10e6
        }
    }
}

extension Masts.Carrier.Kind {
    var color: Color {
        switch self {
        case .lte: Job.masts.color
        case .umts: .orange
        case .gsm: .teal
        case .other: .secondary
        }
    }
}
