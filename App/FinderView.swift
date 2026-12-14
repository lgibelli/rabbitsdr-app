import SwiftUI

/// The search for one thermometer: how strong it is here, when it sends next, and where it was strongest.
struct FinderView: View {
    /// The end of the scale, dB. Beside the antenna a thermometer comes close to it.
    static let most: Float = 100
    @Environment(AppModel.self) private var model
    let hunt: Hunt

    private var sensor: Sensor? { model.sensors.first { $0.id == hunt.key } }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button("All Sensors", systemImage: "chevron.left") { model.find(nil) }.keyboardShortcut(.cancelAction)
                if let r = sensor?.reading {
                    Text(r.model).font(.headline)
                    Text("\(r.temperature.formatted(.number.precision(.fractionLength(1)))) °C, \(r.details)").foregroundStyle(.secondary).lineLimit(1)
                }
                InfoButton(about: .finding)
                Spacer()
                Toggle("Beep", systemImage: model.beeps ? "speaker.wave.2" : "speaker.slash", isOn: $model.beeps).toggleStyle(.button)
                    .help("One tone for each transmission, higher when it’s stronger")
                if model.playing == .live { Button("Go On Searching") { model.stopPlaying() }.buttonStyle(.borderedProminent).help("The search waits while you listen live") }
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    now
                    Divider()
                    places
                }
                .padding(20).frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: Here and now

    private var now: some View {
        HStack(alignment: .center, spacing: 28) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(hunt.last.map { "\($0.isCut ? "> " : "")\(Int($0.strength.rounded()))" } ?? "–").font(.system(size: 72, weight: .semibold)).monospacedDigit()
                        .contentTransition(.numericText()).animation(.default, value: hunt.last)
                    Text("dB").font(.title2).foregroundStyle(.secondary)
                }
                Text(change).foregroundStyle(.secondary)
            }
            .frame(width: 210, alignment: .leading).accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 10) {
                Meter(strength: hunt.last?.strength, best: hunt.places.compactMap(\.strength).max(), level: hunt.level)
                TimelineView(.periodic(from: .now, by: 0.5)) { t in Countdown(hunt: hunt, now: t.date, isListening: model.listeningForSensors) }
                Text(hunt.down > 0 ? "The receiver is turned down by \(Int(hunt.down.rounded())) dB to keep up with it." : " ").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var change: String {
        guard let l = hunt.last else { return "Not heard yet" }
        guard let b = hunt.before else { return "above the noise" }
        let d = Int((l.strength - b.strength).rounded())
        return d == 0 ? "as strong as before" : "\(abs(d)) dB \(d > 0 ? "stronger" : "weaker") than before"
    }

    // MARK: Places

    @ViewBuilder private var places: some View {
        let best = hunt.places.compactMap(\.strength).max()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Places").font(.title3.weight(.semibold))
                Spacer()
                if hunt.places.count > 1 || hunt.last != nil { Button("Start Again") { model.hunt?.startAgain() } }
                Button("New Place") { model.hunt?.move() }.buttonStyle(.borderedProminent)
                    .disabled(hunt.places.first { $0.id == hunt.here }?.heard.isEmpty != false)
                    .help("Press this when the receiver is somewhere else, for example at the next drawer")
            }
            ForEach(hunt.places) { p in
                PlaceRow(place: p, isHere: p.id == hunt.here, isBest: p.strength != nil && p.strength == best && hunt.places.count > 1)
            }
            Text(advice).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
    }

    private var advice: String {
        switch hunt.verdict {
        case .waiting: "Put the receiver down where you want to begin, and wait until the thermometer has sent."
        case .onePlace: "Now take the receiver somewhere else and press New Place. Hold the antenna the same way each time."
        case .clear(let p, let by): "\(p.name) is the strongest, by \(Int(by.rounded())) dB. Look there, or compare smaller steps around it."
        case .open(let a, let b, _): "\(a.name) and \(b.name) are too close to call. Wait for more transmissions at both. If they stay equal, unscrew the antenna and hold only the receiver to each place."
        case .tooStrong: "It’s stronger than the receiver can measure, so it must be very close. Unscrew the antenna and go on."
        }
    }
}

/// Filled up to the last transmission, with a mark at the best place. The thin line shows what arrives at this moment.
private struct Meter: View {
    let strength: Float?, best: Float?, level: Float
    var body: some View {
        GeometryReader { g in
            let x = { (v: Float) in g.size.width * CGFloat(max(0, min(1, v / FinderView.most))) }
            VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                    if let strength { RoundedRectangle(cornerRadius: 6).fill(Color.accentColor).frame(width: max(6, x(strength))) }
                    if let best { Rectangle().fill(.primary).frame(width: 2).offset(x: x(best) - 1) }
                }
                .frame(height: 34).animation(.spring(duration: 0.4), value: strength)
                Capsule().fill(Color.secondary).frame(width: max(5, x(level)), height: 5).animation(.linear(duration: 0.1), value: level)
            }
        }
        .frame(height: 44)
        .help("The bar is the last transmission, the line across it the best place so far. The thin line below shows everything that arrives at 433.92 MHz right now.")
        .accessibilityHidden(true)
    }
}

private struct Countdown: View {
    let hunt: Hunt, now: Date, isListening: Bool
    var body: some View {
        HStack(spacing: 10) {
            if isListening, let every = hunt.rhythm.every, let left = hunt.rhythm.next(after: now) {
                ProgressView(value: min(1, max(0, 1 - left / every))).progressViewStyle(.circular).controlSize(.small)
                Text(text(left)).monospacedDigit()
            } else if isListening {
                ProgressView().controlSize(.small)
                Text("It sends about once a minute. After two transmissions the app knows when the next one comes.")
            } else { Text("Not listening now.") }
        }
        .frame(minHeight: 20)
    }
    private func text(_ left: TimeInterval) -> String {
        let missed = hunt.rhythm.missed(by: now), next = left < 1 ? "It should send now." : "It sends again in \(Int(left.rounded(.up))) s."
        if missed > 0 { return "\(missed == 1 ? "One transmission" : "\(missed) transmissions") not heard. \(next)" }
        return left < 8 ? "Stand still. \(next)" : next
    }
}

private struct PlaceRow: View {
    @Environment(AppModel.self) private var model
    let place: Hunt.Place, isHere: Bool, isBest: Bool

    var body: some View {
        HStack(spacing: 12) {
            Button("Back to \(place.name)", systemImage: isHere ? "location.fill" : "location") { model.hunt?.goBack(to: place.id) }
                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(isHere ? Color.accentColor : .secondary)
                .help(isHere ? "The receiver is here" : "Press this when the receiver is here again")
            TextField("Name", text: Binding { place.name } set: { model.hunt?.rename(place.id, $0) }).textFieldStyle(.plain)
                .fontWeight(isBest ? .semibold : .regular).frame(width: 150)
            GeometryReader { g in
                let x = { (v: Float) in g.size.width * CGFloat(max(0, min(1, v / FinderView.most))) }
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary.opacity(0.5))
                    if let s = place.strength { RoundedRectangle(cornerRadius: 4).fill(isBest ? Color.accentColor : Color.secondary.opacity(0.5)).frame(width: max(4, x(s))) }
                    ForEach(Array(place.heard.enumerated()), id: \.offset) { _, h in
                        Circle().fill(.background).stroke(.primary, lineWidth: 1).frame(width: 7, height: 7).offset(x: x(h.strength) - 3.5)
                    }
                }
            }
            .frame(height: 18).help("The bar is the middle of all transmissions here, each dot is one of them")
            Text(place.strength.map { "\(Int($0.rounded())) dB" } ?? (isHere ? "waiting" : "–")).monospacedDigit().foregroundStyle(place.strength == nil ? .secondary : .primary)
                .frame(width: 60, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
    }
}
