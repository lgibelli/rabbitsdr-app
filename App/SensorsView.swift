import SwiftUI

/// Wireless thermometers within range: what they say and how strongly they arrive.
struct SensorsView: View {
    @Environment(AppModel.self) private var model
    /// Whose last message is shown, bit by bit.
    @State private var opened: String?

    /// A click shows the message and plays it. Another one closes it.
    private func open(_ id: String, _ t: Telegram?) {
        model.replay.stop()
        opened = opened == id ? nil : id
        if opened != nil, let t { model.play(t) }
    }

    var body: some View {
        if let hunt = model.hunt { FinderView(hunt: hunt) } else { all.onAppear { if let e = model.arrive(.thermometer, .tyre) { opened = e.kind == .tyre ? model.cars.first { $0.id == e.about }?.wheels.first?.id : e.about } } }
    }

    private var all: some View {
        VStack(spacing: 0) {
            controls.padding(16)
            Divider()
            if model.sensors.isEmpty, model.strangers.isEmpty, model.cars.isEmpty {
                ContentUnavailableView(model.listeningForSensors ? "Waiting for a transmission" : "Nothing heard yet", systemImage: "thermometer.medium",
                                       description: Text(model.listeningForSensors ? "Most thermometers send every 30 to 60 seconds. Some tyres send every minute or two, others only while the car moves." : "Start listening to find them."))
            } else { list }
        }
    }

    @ViewBuilder private var controls: some View {
        @Bindable var model = model
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Wireless thermometers, weather sensors and the pressure sensors in car tyres send short messages at 433.92 MHz.")
                    InfoButton(about: .thermometer)
                }
                if model.listeningForSensors, !model.hasSensorReceiver { MissedPass() }
                if model.hasSensorReceiver { Text("Your RTL-SDR listens for them all the time, while the Airspy does the rest.").foregroundStyle(.secondary) }
                else if !model.isDemo, model.receiver == .airspy {
                    Text("The Airspy HF+ can’t tune there by itself. It needs an RTL-SDR beside it, or a converter between the antenna and the receiver.").foregroundStyle(.secondary)
                    HStack {
                        Text("My converter moves 433.92 MHz to")
                        TextField("MHz", value: $model.converted, format: .number.precision(.fractionLength(0...4)).grouping(.never))
                            .frame(width: 90).multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).disabled(model.listeningForSensors)
                        Text("MHz")
                        if model.converted > 0, !model.canReachSensors { Text("The receiver can’t hear that.").foregroundStyle(.red) }
                    }
                }
            }
            Spacer()
            if model.hasSensorReceiver { EmptyView() }
            else if model.listeningForSensors { Button("Stop Listening") { model.stopSensors() } }
            else { Button("Listen") { model.startSensors() }.buttonStyle(.borderedProminent).disabled(!model.running || !model.canReachSensors) }
        }
    }

    private var list: some View {
        // Not a List: that keeps its scroll position when a stronger sensor moves to the top, hiding it.
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.sensors.sorted { ($0.strengths.last ?? 0) > ($1.strengths.last ?? 0) }) { s in
                    SensorRow(sensor: s, isOpen: opened == s.id) { open(s.id, s.telegram) }
                    if opened == s.id, let t = s.telegram { TelegramView(telegram: t, time: s.lastSeen).id(s.id) }
                    Divider()
                }
                if !model.sensors.isEmpty {
                    Text("Click a thermometer to see and hear its last message, bit by bit. The bars show how strong the last ones were. Find It helps you walk towards a thermometer and measures how strong it is at each place.")
                        .font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
                }
                if !model.cars.isEmpty {
                    HStack(spacing: 6) { Text("Tyres").font(.headline); InfoButton(about: .tyre) }.padding(.top, 12)
                    ForEach(model.cars.sorted { $0.snr > $1.snr }) { c in
                        CarRow(car: c, opened: opened) { open($0.id, $0.telegram) }
                        if let w = c.wheels.first(where: { $0.id == opened }), let t = w.telegram { TelegramView(telegram: t, time: w.lastSeen).id(w.id) }
                        Divider()
                    }
                    Text("Below each pressure is the number that this sensor sends. Click it to see and hear how it’s sent. Wheels whose numbers begin the same are shown as one car, which is a good guess but not certain. Several makes of car use the same type of sensor, so it doesn’t tell which car it is. Cars are forgotten after an hour, and never saved.")
                        .font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
                }
                if !model.strangers.isEmpty {
                    Text("Formats this app doesn’t know").font(.headline).padding(.top, 12)
                    ForEach(model.strangers.sorted { $0.lastSeen > $1.lastSeen }) { s in
                        StrangerRow(stranger: s)
                        Divider()
                    }
                }
            }
            .padding(.horizontal, 16)
            .animation(.default, value: model.sensors.map(\.strengths.last))
        }
    }
}

private struct CarRow: View {
    let car: Car, opened: String?, open: (Car.Wheel) -> Void

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "car.side").font(.title2).foregroundStyle(.secondary).frame(width: 40).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    ForEach(car.wheels) { w in
                        Button { open(w) } label: { VStack(alignment: .leading, spacing: 0) {
                            Text(w.tyre.pressure, format: .number.precision(.fractionLength(2))).font(.title2.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(car.gap != nil && w.tyre.pressure == car.wheels.map(\.tyre.pressure).min() ? Color.red : .primary)
                            Text(w.id.uppercased()).font(.callout.monospaced()).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 6).padding(.vertical, 2).background(opened == w.id ? Color.accentColor.opacity(0.16) : .clear, in: .rect(cornerRadius: 6)).contentShape(.rect) }
                        .buttonStyle(.plain).padding(.leading, -6)
                        .help("\(Int(w.snr)) dB, \(ago(w.lastSeen)). Click to see and hear the message.")
                    }
                    Text("bar").foregroundStyle(.secondary)
                }
                Text(details).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(Int(car.snr)) dB").monospacedDigit().frame(width: 52, alignment: .trailing).help("Strength above the noise")
            Text(ago(car.lastSeen)).foregroundStyle(.secondary).frame(width: 92, alignment: .trailing)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    private var details: String {
        var parts = [car.wheels.count == 1 ? "1 wheel so far" : "\(car.wheels.count) wheels", "\(car.wheels.count == 1 ? "sensor" : "sensors") of the \(car.wheels[0].tyre.make)"]
        let heat = car.wheels.compactMap(\.tyre.temperature)
        if let low = heat.min(), let high = heat.max() { parts.append(low == high ? "\(Int(low)) °C" : "\(Int(low)) to \(Int(high)) °C") }
        if let g = car.gap { parts.append("one is \(g.formatted(.number.precision(.fractionLength(1)))) bar lower than another") }
        return parts.joined(separator: ", ")
    }
}

private struct StrangerRow: View {
    let stranger: Stranger

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(stranger.timing)
                Spacer()
                Text("\(Int(stranger.snr)) dB").monospacedDigit()
                Text(stranger.times == 1 ? "once" : "\(stranger.times) times").foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
                Text(ago(stranger.lastSeen)).foregroundStyle(.secondary).frame(width: 92, alignment: .trailing)
            }
            if !stranger.bits.isEmpty { Text(stranger.bits).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .padding(.vertical, 8)
    }
}

private struct SensorRow: View {
    @Environment(AppModel.self) private var model
    let sensor: Sensor, isOpen: Bool, open: () -> Void

    var body: some View {
        let r = sensor.reading
        HStack(spacing: 16) {
            Button("The last message", systemImage: isOpen ? "chevron.down" : "chevron.right", action: open).labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 12)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(r.temperature, format: .number.precision(.fractionLength(1))).font(.largeTitle.weight(.semibold)).monospacedDigit()
                Text("°C").font(.title3).foregroundStyle(.secondary)
            }
            .frame(width: 112, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.model).font(.headline)
                Text(r.details).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(sensor.strengths.enumerated()), id: \.offset) { i, v in
                    RoundedRectangle(cornerRadius: 1.5).fill(i == sensor.strengths.count - 1 ? Color.accentColor : Color.secondary.opacity(0.5))
                        .frame(width: 6, height: max(3, CGFloat(min(50, v)) / 50 * 34))
                }
            }
            .frame(height: 34, alignment: .bottom).accessibilityHidden(true)
            Text("\(Int(sensor.strengths.last ?? 0)) dB").monospacedDigit().frame(width: 52, alignment: .trailing).help("Strength above the noise")
            Text(ago(sensor.lastSeen)).foregroundStyle(.secondary).frame(width: 92, alignment: .trailing)
            Button("Find It") { model.find(sensor) }.disabled(!model.running || !model.canReachSensors && !model.hasSensorReceiver)
                .help("Walk around with the receiver and see where this thermometer is strongest")
        }
        .padding(.vertical, 6).contentShape(.rect).onTapGesture(perform: open)
        .help("Click to see and hear the last message")
        .accessibilityElement(children: .contain)
    }
}

extension Reading {
    /// What there is besides the temperature, in one line.
    var details: String {
        var parts: [String] = []
        if let humidity { parts.append("\(humidity) % humidity") }
        if let channel { parts.append("channel \(channel)") }
        parts.append("ID \(id)")
        if batteryLow == true { parts.append("battery low") }
        return parts.joined(separator: ", ")
    }
}
