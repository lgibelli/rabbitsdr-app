import SwiftUI

/// At the foot of the sidebar: how to set up the antenna for the page that is open, or, on a page of everything, for all
/// that is switched on. Folded, it says it in a few words. Advice, not a measurement.
struct AntennaBox: View {
    @Environment(AppModel.self) private var model
    @AppStorage("antennaBoxOpen") private var isOpen = true

    var body: some View {
        let a = model.antennaAdvice
        Group {
            if isOpen {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(.tint)
                        Text("Antenna Setup").fontWeight(.semibold).foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Button { withAnimation(.snappy) { isOpen = false } } label: { Image(systemName: "chevron.down").fontWeight(.semibold).frame(width: 18, height: 18) }
                            .buttonStyle(.borderless).help("Fold the advice on the antenna").accessibilityLabel("Fold")
                    }
                    .font(.caption)
                    HStack(alignment: .top, spacing: 10) {
                        AntennaPicture(stance: a.stance).frame(width: 40, height: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(a.title).font(.callout.weight(.semibold))
                            Text(a.why).font(.caption).foregroundStyle(.secondary)
                            Link("More about antennas", destination: URL(string: "https://rabbitsdr.com/antenna/")!).font(.caption)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 10)
                .background(.background, in: .rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
                .accessibilityElement(children: .contain).accessibilityLabel("Antenna Setup")
            } else {
                Button { withAnimation(.snappy) { isOpen = true } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(.tint)
                        Text("Antenna: \(a.short)").lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.background, in: .capsule)
                    .overlay { Capsule().strokeBorder(.separator) }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain).help("How to set up the antenna for this page")
            }
        }
        .padding(.horizontal, 10).padding(.bottom, 10).padding(.top, 4)
    }
}

extension AppModel {
    /// For the page open; for a page of everything, a middle for all that is switched on.
    var antennaAdvice: AntennaAdvice {
        if let s = subject, var a = Antenna.advice(for: s) {
            if s == .satellites || s == .images, let p = nextPass {
                a.why += p.rises <= Date() ? " A pass is on now." : " Next pass at \(moment(p.rises)), \(p.satellite)."
            }
            return a
        }
        return Antenna.compromise(for: Subject.allCases.filter { s in s.turnable.map { state($0) == .on } ?? false })
    }
}

/// The antenna as the advice says to set it up: standing, lying flat in a V seen from above, or a wire from a window.
struct AntennaPicture: View {
    let stance: AntennaAdvice.Stance

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func line(_ points: [CGPoint], _ width: CGFloat, dashed: Bool = false, faint: Bool = false) {
                var p = Path(); p.addLines(points)
                var c = context; if faint { c.opacity = 0.35 }
                c.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dashed ? [2, 3] : []))
            }
            let foot = Path(roundedRect: CGRect(x: w / 2 - 5, y: h / 2 - 5, width: 10, height: 10), cornerRadius: 2.5)
            switch stance {
            case .upright:
                line([CGPoint(x: w / 2, y: 3), CGPoint(x: w / 2, y: h / 2)], 2)
                line([CGPoint(x: w / 2, y: h / 2), CGPoint(x: w / 2, y: h - 3)], 2)
                context.fill(foot, with: .color(.accentColor))
            case .flat:
                // Seen from above: the arms open to 120°, along north and south.
                let c = CGPoint(x: w * 0.32, y: h / 2), arm = h * 0.42
                line([CGPoint(x: c.x, y: 2), CGPoint(x: c.x, y: h - 2)], 1, dashed: true, faint: true)
                line([c, CGPoint(x: c.x + arm * 0.866, y: c.y - arm * 0.5)], 2)
                line([c, CGPoint(x: c.x + arm * 0.866, y: c.y + arm * 0.5)], 2)
                context.fill(Path(roundedRect: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10), cornerRadius: 2.5), with: .color(.accentColor))
                context.draw(Text("N").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary), at: CGPoint(x: c.x + 6, y: 5))
            case .wire:
                // A window on the left, the wire out of it to a pole.
                line([CGPoint(x: 3, y: h * 0.45), CGPoint(x: w * 0.42, y: h * 0.45), CGPoint(x: w * 0.42, y: h - 6), CGPoint(x: 3, y: h - 6), CGPoint(x: 3, y: h * 0.45)], 1, faint: true)
                line([CGPoint(x: w * 0.22, y: h - 9), CGPoint(x: w * 0.22, y: h * 0.55), CGPoint(x: w - 4, y: 6)], 1.5)
                line([CGPoint(x: w - 4, y: 4), CGPoint(x: w - 4, y: h - 2)], 2.5, faint: true)
            }
        }
        .accessibilityHidden(true)
    }
}
