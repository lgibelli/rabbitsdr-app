import SwiftUI

/// When the weather satellites pass within the next 24 hours.
struct PassesView: View {
    @Environment(AppModel.self) private var model
    let show: (Pass) -> Void
    var body: some View {
        if model.watchesSatellites {
            TimelineView(.everyMinute) { time in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Weather pictures").font(.headline)
                        InfoButton(about: .weatherSatellite)
                        Text(explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if model.place?.name != nil, !model.isDemo { SettingsButton(title: "Set My Place", tab: .general) }
                    }
                    if model.place != nil {
                        ScrollView(.horizontal) {
                            HStack(spacing: 10) { ForEach(model.passes(after: time.date)) { p in Button { show(p) } label: { card(p, time.date) }.buttonStyle(.plain) } }
                        }
                        .scrollIndicators(.never)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
        } else {
            HStack { Text("Weather pictures are left out, so the receiver doesn’t wait for these satellites.").foregroundStyle(.secondary); Spacer(); Button("Receive Them") { model.turn(.pictures, on: true) } }.padding(16)
        }
    }

    private var explanation: String {
        guard let place = model.place else { return "Enter your place in Settings to see them." }
        var t = place.name.map { "Roughly, for \($0). " } ?? ""
        if let d = model.orbits.map(\.measured).min(), Date().timeIntervalSince(d) > 30 * 86_400 { t += "The orbits are from \(d.formatted(date: .abbreviated, time: .omitted)), so times may be some minutes off. " }
        return t + "The higher a satellite climbs, the better its picture."
    }

    private func card(_ p: Pass, _ now: Date) -> some View {
        let here = p.rises <= now
        return VStack(alignment: .leading, spacing: 2) {
            Text(here ? "Now, until \(moment(p.sets))" : "\(p.begins) to \(moment(p.sets))").fontWeight(.semibold).monospacedDigit()
            Text(p.peak).foregroundStyle(p.height >= 30 ? .primary : .secondary)
            Text(p.satellite).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(here ? AnyShapeStyle(Category.satellite.color.opacity(0.25)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .help("Click to watch it on the globe. From the \(Compass.name(p.from)) to the \(Compass.name(p.to)), highest at \(moment(p.top)). The times are for at least \(Int(Pass.horizon))° above the horizon.")
        .accessibilityElement(children: .combine)
    }
}

/// Staying with one thing leaves no time for anything else, so it says what that costs.
struct MissedPass: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        TimelineView(.everyMinute) { time in
            if !model.isDemo, let p = model.passes(after: time.date).first(where: { $0.height >= 30 }), p.rises.timeIntervalSince(time.date) < 2 * 3_600 {
                Label("A weather satellite passes from \(p.begins) to \(moment(p.sets)), \(Int(p.height.rounded()))° high. To get its picture, let the receiver take turns by then.", systemImage: "cloud.sun.rain")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension Pass {
    /// With the day, unless it's today.
    var begins: String { Calendar.current.isDateInToday(rises) ? moment(rises) : rises.formatted(.dateTime.weekday().hour().minute()) }
}
func moment(_ d: Date) -> String { d.formatted(.dateTime.hour().minute()) }
