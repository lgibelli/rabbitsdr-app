import SwiftUI

struct FamousView: View {
    @Environment(AppModel.self) private var model

    private var groups: [(String, [Famous])] {
        let q = model.query.trimmingCharacters(in: .whitespaces).lowercased()
        let list = model.famous.filter { f in q.isEmpty || f.name.lowercased().contains(q) || f.story.lowercased().contains(q) || f.group.lowercased().contains(q) }
        var out: [(String, [Famous])] = []
        for f in list { if let i = out.firstIndex(where: { $0.0 == f.group }) { out[i].1.append(f) } else { out.append((f.group, [f])) } }
        return out
    }

    var body: some View {
        PageHeader("Famous signals", "Transmissions worth looking for, the stories behind them, and when they are on the air.", about: .reach)
        Divider()
        if groups.isEmpty { ContentUnavailableView.search(text: model.query).frame(maxWidth: .infinity, maxHeight: .infinity) } else {
            TimelineView(.everyMinute) { time in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        ForEach(groups, id: \.0) { name, list in
                            VStack(alignment: .leading, spacing: 18) {
                                Text(name).font(.title2.weight(.semibold))
                                ForEach(list) { FamousRow(famous: $0, now: time.date) }
                            }
                        }
                    }
                    .padding(20).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct FamousRow: View {
    @Environment(AppModel.self) private var model
    let famous: Famous, now: Date

    private func heard(_ hz: Double) -> Signal? { model.signals.filter { abs($0.hz - hz) < 300 && !$0.bare && (hz > 100_000 || $0.station != nil) }.max { $0.lastSeen < $1.lastSeen } }

    var body: some View {
        let onAir = famous.onAir(now)
        HStack(alignment: .top, spacing: 14) {
            // A newer list may name a symbol that this version of macOS doesn’t have.
            Image(systemName: NSImage(systemSymbolName: famous.symbol, accessibilityDescription: nil) == nil ? "star" : famous.symbol).font(.title2).foregroundStyle(.secondary).frame(width: 30)
            VStack(alignment: .leading, spacing: 8) {
                Text(famous.name).font(.headline)
                Text(famous.story).fixedSize(horizontal: false, vertical: true)
                Text(famous.advice(now)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !famous.places.isEmpty { Flow(spacing: 8) { ForEach(famous.places, id: \.self) { button($0.hz, $0.mode, $0.label) } } }
                ForEach(onAir, id: \.what) { s in
                    HStack(spacing: 10) {
                        Text("On the air now: \(s.what)").fontWeight(.medium)
                        ForEach(s.khz, id: \.self) { button($0 * 1e3, s.mode, "") }
                    }
                }
                if !famous.slots.isEmpty, let next = famous.next(after: now) {
                    Text("Next: \(next.slot.what) at \(next.starts.formatted(Calendar.current.isDate(next.starts, inSameDayAs: now) ? .dateTime.hour().minute() : .dateTime.weekday(.wide).hour().minute())), \(next.slot.khz.map { megahertz($0 * 1e3) }.joined(separator: " and "))")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func button(_ hz: Double, _ mode: Mode, _ label: String) -> some View {
        let s = heard(hz), active = model.playing == .live && model.current.map { abs($0.hz - hz) < 300 } == true
        return Button { model.listen(hz: hz, mode: mode) } label: {
            Label {
                Text(megahertz(hz) + (label.isEmpty ? "" : ", \(label)") + (s.map { ", \(Int($0.snr)) dB" } ?? ""))
            } icon: { Image(systemName: active ? "speaker.wave.2.fill" : s == nil ? "play" : "play.fill") }
        }
        .disabled(!model.running).help(s.map { "Heard \(ago($0.lastSeen)). Click to listen." } ?? "Not noticed yet. Click to listen anyway.")
    }
}

/// Lays buttons out in lines, like words.
struct Flow: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(bounds.width, subviews).points) { v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
    }
    private func place(_ width: CGFloat, _ views: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, widest: CGFloat = 0, points: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += tall + spacing; tall = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width + spacing; tall = max(tall, s.height); widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + tall), points)
    }
}
