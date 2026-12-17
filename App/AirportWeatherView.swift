import SwiftUI

/// A METAR, SPECI or TAF as it came, group by group, and what each group says. Pointing at a group marks it in both.
struct AirportWeatherView: View {
    let report: AirportWeather
    @State private var pointed: Int?

    var body: some View {
        let groups = Array(report.groups.enumerated())
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) { Text(report.title).font(.headline); InfoButton(about: .airportWeather) }
            Flow(spacing: 4) {
                ForEach(groups, id: \.offset) { k, g in
                    Text(g.code).font(.body.monospaced()).padding(.horizontal, 5).padding(.vertical, 2)
                        .background(fill(k, g), in: .rect(cornerRadius: 4))
                        .overlay { if !g.isRead { RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.5), style: .init(lineWidth: 1, dash: [3, 2])) } }
                        .onHover { point(k, $0) }
                }
            }
            .accessibilityElement().accessibilityLabel("The report as received").accessibilityValue(report.groups.map(\.code).joined(separator: " "))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(groups, id: \.offset) { k, g in
                    GridRow {
                        Text(g.code).font(.callout.monospaced()).foregroundStyle(pointed == k ? Color.accentColor : .primary)
                            .padding(.leading, g.inChange ? 14 : 0).frame(maxWidth: 190, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        Text(g.isRead ? g.meaning : "Not read").foregroundStyle(g.isRead ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                            .fontWeight(g.isChange ? .semibold : .regular).fixedSize(horizontal: false, vertical: true)
                    }
                    .contentShape(.rect).onHover { point(k, $0) }
                }
            }
            .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func point(_ k: Int, _ inside: Bool) { if inside { pointed = k } else if pointed == k { pointed = nil } }
    private func fill(_ k: Int, _ g: AirportWeather.Group) -> some ShapeStyle {
        if pointed == k { return AnyShapeStyle(Color.accentColor.opacity(0.25)) }
        if g.isChange { return AnyShapeStyle(Color.accentColor.opacity(0.12)) }
        return AnyShapeStyle(g.isRead ? Color.secondary.opacity(k % 2 == 0 ? 0.16 : 0.08) : .clear)
    }
}
