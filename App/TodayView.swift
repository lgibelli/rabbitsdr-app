import SwiftUI

/// One look at everything: a tile for each subject with its latest news, by how far it came.
struct TodayPage: View {
    @Environment(AppModel.self) private var model
    /// How many messages there were in the last hour, and how far away the farthest station is.
    @State private var traffic: (messages: Int, farthest: Double?) = (0, nil)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { time in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Today").font(.title2.weight(.semibold))
                            Text("\(time.date.formatted(.dateTime.weekday(.wide).day().month(.wide))). What your antenna picked up, by how far it came.").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("How Far Waves Travel") { UserDefaults.standard.set(HowItWorks.reach.name, forKey: "explained"); model.page = .howItWorks }
                    }
                    .padding(.bottom, 16)
                    let counts = model.counts
                    group("Close by", .close, "Small transmitters in and around the house. After a hundred metres or so their signal is gone.") { thermometer; tyres }
                    group("In line of sight", .sight, "Above 30 MHz, waves travel straight. You receive what your antenna could see: towers, ships, planes, satellites.") { localRadio(counts); masts; aircraft(counts); ships(counts); satellites }
                    group("Over the horizon", .horizon, "Below 30 MHz, waves follow the ground or bounce off layers high in the air. How far depends on the hour.") { worldRadio(counts); beacons; famous(time.date) }
                    group("Near and far", nil, "People and computers use every kind of wave.") { people; data; images; unknown(counts) }
                }
                .padding(20)
            }
        }
        // The last hour moves on also when nothing new comes.
        .task(id: model.messages.first?.id) { while !Task.isCancelled { await count(); try? await Task.sleep(for: .seconds(60)) } }
    }

    private func group(_ name: String, _ reach: Distance?, _ text: String, @ViewBuilder tiles: () -> some View) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(name).font(.headline)
                    WayPicture(reach: reach).frame(height: 56).clipShape(.rect(cornerRadius: 8))
                    Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 190)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12, alignment: .top)], spacing: 12) { tiles() }
            }
            .padding(.vertical, 16)
        }
    }

    private func go(_ s: Subject) { model.page = .subject(s) }
    private func count() async {
        let start = Date(timeIntervalSinceNow: -3_600), recent = model.messages.filter { $0.time >= start }, here = model.place
        traffic = await Task.detached {
            let stations = Traffic(recent, since: start, where: { _ in true }).stations.values
            return (recent.count, here.flatMap { h in stations.filter { $0.heard != nil }.map { h.away($0.latitude, $0.longitude).distance }.max() })
        }.value
    }
    private func plural(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
    /// What to say where nothing has come yet.
    private var waiting: String { !model.running ? "The receiver is off." : model.firstSweep != nil ? "The receiver is still looking around for the first time." : "Nothing received yet. The receiver comes by in turn." }

    // MARK: Close by

    private var thermometer: some View {
        let s = model.sensors.max { $0.lastSeen < $1.lastSeen }, n = model.sensors.count
        return Tile(.sensors, "Thermometers", big: !model.canHear(.sensors) ? "Out of reach" : s.map { "\($0.reading.temperature.formatted(.number.precision(.fractionLength(1)))) °C" } ?? "None yet",
                    text: !model.canHear(.sensors) ? "They send at 433.92 MHz, and the Airspy HF+ stops at 260 MHz. This needs an RTL-SDR." : s.map { "\($0.reading.model), \(ago($0.lastSeen)). \(n == 1 ? "The only one so far." : "\(n) thermometers in all.")" } ?? left(.sensors) ?? "They send about once a minute, at 433.92 MHz.") {
            if let s { Button("Find It") { go(.sensors); model.find(s) }.disabled(!model.running || !model.canHear(.sensors)).help("Walk around with the receiver and see where this thermometer is strongest") }
            else if left(.sensors) != nil { include(.sensors) }
        } open: { go(.sensors) }
    }
    private var tyres: some View {
        let c = model.cars.max { $0.lastSeen < $1.lastSeen }, low = c?.wheels.map(\.tyre.pressure).min()
        return Tile(.sensors, "Tyres", symbol: "car.side", big: low.map { "\($0.formatted(.number.precision(.fractionLength(1)))) bar" } ?? "None lately",
                    text: c.map { "The softest of \(plural($0.wheels.count, "wheel", "wheels")), \(ago($0.lastSeen)). \(plural(model.cars.count, "car", "cars")) in the last hour. Cars are never saved." } ?? "Sensors inside the wheels of passing cars. They are forgotten after an hour and never saved.") {} open: { go(.sensors) }
    }

    // MARK: In line of sight

    private func strongest(_ s: Subject) -> Signal? { model.listed(Choice(subject: s)).filter { $0.playable && !$0.bare }.max { $0.snr < $1.snr } }
    private func station(_ s: Signal) -> String { "\(s.station.map { "\($0) on " } ?? "The one on ")\(megahertz(s.hz)) is the strongest." }
    @ViewBuilder private func tune(_ s: Signal?) -> some View {
        if let s { Button("Tune In", systemImage: "antenna.radiowaves.left.and.right") { model.listen(s) }.disabled(!model.running).help("Listen live to \(s.station ?? megahertz(s.hz))") }
    }
    private func localRadio(_ n: [Subject: Int]) -> some View {
        let s = strongest(.localRadio)
        return Tile(.localRadio, big: plural(n[.localRadio] ?? 0, "station", "stations"), text: s.map { s in station(s) + (s.text.map { " It sends “\($0.onOneLine.prefix(60))”." } ?? "") } ?? waiting) { tune(s) } open: { go(.localRadio) }
    }
    private func aircraft(_ n: [Subject: Int]) -> some View {
        let all = model.inSight(.planes), near = all.filter { $0.away != nil }.min { $0.sortDistance < $1.sortDistance }, texts = model.messages.count { $0.kind == .acars && $0.time > Date(timeIntervalSinceNow: -3_600) }
        let others = "\(plural(n[.aircraft] ?? 0, "frequency", "frequencies")) with voices or beacons" + (texts > 0 ? ", \(plural(texts, "text message", "text messages")) in the last hour." : ".")
        return Tile(.aircraft, big: model.canHear(.planes) && model.isOn(.planes) ? plural(all.count, "plane", "planes") : plural(n[.aircraft] ?? 0, "frequency", "frequencies"),
                    text: (near.map { "\($0.title) is the nearest, \(kilometres($0.away!.distance)) to the \(Compass.name($0.away!.direction)). " } ?? "") + others + (model.canHear(.planes) ? "" : " To see planes on a map, it takes an RTL-SDR.")) {
            if model.canHear(.planes) { if left(.planes) != nil { include(.planes) } else { Button("Show the Map") { UserDefaults.standard.set("On the Map", forKey: "aircraftPart"); go(.aircraft) } } }
        } open: { go(.aircraft) }
    }
    private func ships(_ n: [Subject: Int]) -> some View {
        let all = model.crafts(.ships), near = all.filter { $0.away != nil }.min { $0.sortDistance < $1.sortDistance }
        return Tile(.ships, big: left(.ships) != nil ? "Left out" : plural(all.count, "ship", "ships"),
                    text: left(.ships) ?? near.map { "\($0.title) is the nearest, \(kilometres($0.away!.distance)) to the \(Compass.name($0.away!.direction))." } ?? (all.isEmpty ? "Far from the sea and from large rivers there is nothing to hear." : "None of them said where it is yet.")) {
            if left(.ships) != nil { include(.ships) }
        } open: { go(.ships) }
    }
    private var masts: some View {
        let all = model.carriers, phones = all.filter { $0.kind == .lte }, strongest = phones.max { $0.level < $1.level }
        return Tile(.masts, big: !model.canHear(.masts) ? "Out of reach" : left(.masts) != nil ? "Left out" : model.masts.isEmpty ? "Not measured yet" : plural(phones.count, "LTE or 5G carrier", "LTE or 5G carriers"),
                    text: !model.canHear(.masts) ? "They send between 700 and 1500 MHz, and the Airspy HF+ stops at 260 MHz. This needs an RTL-SDR." : left(.masts) ?? strongest.map { "The strongest at \(Masts.megahertz(($0.centre / 1e5).rounded() / 10)) MHz, \(Int($0.level)) dB above the noise. \(plural(all.count, "carrier", "carriers")) in all." } ?? (model.masts.isEmpty ? "The receiver measures the bands phones use once an hour." : "No phone network sends where this receiver can hear.")) {
            if left(.masts) != nil { include(.masts) }
        } open: { go(.masts) }
    }
    private var satellites: some View {
        let p = model.nextPass, last = model.recordings.first { $0.kind == .picture && $0.category == .satellite }, here = p.map { $0.rises <= Date() } == true
        return Tile(.satellites, big: !model.watchesSatellites ? "Left out" : p.map { here ? "Passing now" : "Next at \($0.begins)" } ?? "None today",
                    text: !model.watchesSatellites ? "The receiver doesn’t wait for weather pictures." : (p.map { "\($0.satellite), up to \(Int($0.height.rounded()))° high\(here ? ", until \(moment($0.sets))" : "")." } ?? "Enter your place in Settings to see when they pass.") + (last.map { " The last picture came \(ago($0.start))." } ?? "")) {
            if !model.watchesSatellites { include(.pictures) } else if let last { Button("Show the Picture") { NSWorkspace.shared.open(model.file(last)); model.mark([last], heard: true) } }
        } open: { go(.satellites) }
    }

    // MARK: Over the horizon

    private func worldRadio(_ n: [Subject: Int]) -> some View {
        let s = strongest(.worldRadio)
        return Tile(.worldRadio, big: plural(n[.worldRadio] ?? 0, "station", "stations"), text: s.map { station($0) + " More of them come in after dark." } ?? waiting) { tune(s) } open: { go(.worldRadio) }
    }
    private var beacons: some View {
        let all = Beacons.places(model.signals, project: model.project).filter { $0.kind != .aircraft && $0.heard != nil }, world = model.project.values.count { Date().timeIntervalSince($0.at) < 2 * 3_600 }
        return Tile(.beacons, big: "\(all.count) received", text: "\(world) of the 18 world beacons got through in the last two hours." + (model.clock.map { c in " DCF77 sent \(c.time.formatted(.dateTime.hour().minute()))" + (abs(c.ahead) < 2 ? ", and this Mac agrees." : ". This Mac is \(Int(abs(c.ahead))) s \(c.ahead > 0 ? "ahead" : "behind").") } ?? "")) {} open: { go(.beacons) }
    }
    private func famous(_ now: Date) -> some View {
        let on = model.famous.lazy.compactMap { f in f.onAir(now).first.flatMap { s in s.khz.map { $0 * 1e3 }.first(where: model.receiver.covers).map { (f, s, $0) } } }.first
        let next = on == nil ? model.famous.compactMap { f in f.next(after: now).map { (f, $0) } }.min { $0.1.starts < $1.1.starts } : nil
        return Tile(nil, "Famous signals", symbol: "star", color: .yellow, big: on != nil ? "On the air now" : next.map { "Next at \($0.1.starts.formatted(.dateTime.hour().minute()))" } ?? "Well known",
                    text: on.map { "\($0.0.name): \($0.1.what)" } ?? next.map { "\($0.0.name): \($0.1.slot.what)" } ?? "Transmissions worth looking for, and the stories behind them.") {
            if let on { Button("Tune In, \(megahertz(on.2))", systemImage: "antenna.radiowaves.left.and.right") { model.listen(hz: on.2, mode: on.1.mode) }.disabled(!model.running) }
        } open: { model.page = .famous }
    }

    // MARK: Near and far

    private var people: some View {
        let all = model.recordings.filter { $0.kind == .chatter && !model.isHidden($0.hz) }, new = all.count { !$0.heard }, last = all.first
        return Tile(.people, big: !model.isOn(.voices) && all.isEmpty ? "Left out" : new > 0 ? "\(new) new \(new == 1 ? "conversation" : "conversations")" : plural(all.count, "conversation", "conversations"),
                    text: last.map { "The latest \($0.start > Calendar.current.startOfDay(for: Date()) ? "at" : "on") \(clock($0.start)) on \(megahertz($0.hz))" + ($0.words.map(\.text).flatMap { $0.isEmpty ? nil : ": “\($0.onOneLine.prefix(90))\($0.count > 90 ? "…" : "")”" } ?? ".") } ?? (model.isOn(.voices) ? "The app records when somebody talks. Voices come and go." : "Conversations aren’t recorded.")) {
            if !model.isOn(.voices) { include(.voices) } else if let first = all.last(where: { !$0.heard }) { Button("Play New", systemImage: "play.fill") { model.distance = nil; go(.people); model.play(first, all: true) } }
        } open: { go(.people) }
    }
    private var data: some View {
        Tile(.data, big: left(.messages) != nil ? "Left out" : "\(traffic.messages) in the last hour", text: left(.messages) ?? (traffic.farthest.map { "The farthest station is \(kilometres($0)) away. " } ?? "FT8, WSPR, PSK31, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63, Throb, packet radio and teletype. ") + (model.doing == .messages ? "The receiver is here right now." : "")) {
            if left(.messages) != nil { include(.messages) }
        } open: { go(.data) }
    }
    private var images: some View {
        let all = model.images, last = all.first
        return Tile(.images, big: plural(all.count, "picture", "pictures"), text: last.map { "The latest came \(ago($0.start)), \($0.category == .satellite ? "from a weather satellite" : $0.isMap ? "a weather map for ships" : "from a radio amateur")." } ?? "Amateurs and weather services send some by short wave, and weather satellites from above.") {
            if let last { Button("Show the Picture") { NSWorkspace.shared.open(model.file(last)); model.mark([last], heard: true) } }
        } open: { go(.images) }
    }
    private func unknown(_ n: [Subject: Int]) -> some View {
        Tile(.unknown, big: plural(n[.unknown] ?? 0, "signal", "signals"), text: "At places with no single use. Many come from chargers and lamps in the house.") {} open: { go(.unknown) }
    }

    /// Says so where the receiver doesn't go because somebody didn't want it to.
    private func left(_ j: Job) -> String? { model.canHear(j) && !model.isOn(j) ? "The receiver doesn’t go there, so the others get more time." : nil }
    private func include(_ j: Job) -> some View { Button("Take Turns With \(j == .pictures ? "Satellites" : j.rawValue)") { model.turn(j, on: true) } }
}

/// A subject in a few words. A click anywhere goes to its page; the button does what it says.
private struct Tile<Action: View>: View {
    let title: String, symbol: String, color: Color, big: String, text: String, open: () -> Void
    @ViewBuilder let action: Action
    @State private var over = false

    init(_ subject: Subject?, _ title: String? = nil, symbol: String? = nil, color: Color? = nil, big: String, text: String, @ViewBuilder action: () -> Action, open: @escaping () -> Void) {
        self.title = title ?? subject?.title ?? ""; self.symbol = symbol ?? subject?.symbol ?? "star"; self.color = color ?? subject?.color ?? .secondary
        self.big = big; self.text = text; self.action = action(); self.open = open
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) { Image(systemName: symbol).foregroundStyle(color).frame(width: 18); Text(title).fontWeight(.semibold); Spacer(minLength: 0); Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                    Text(big).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(5).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            action.controlSize(.small)
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .background(over ? AnyShapeStyle(.primary.opacity(0.06)) : AnyShapeStyle(.background), in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(.quaternary) }
        .onHover { over = $0 }
    }
}

/// How the waves get here, drawn: from next door, in a straight line, by way of the sky, or both.
private struct WayPicture: View {
    let reach: Distance?
    var body: some View {
        Canvas { g, size in
            g.scaleBy(x: size.width / 200, y: size.height / 56)
            let ink = GraphicsContext.Shading.color(.primary), thin = StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
            func line(_ p: [(Double, Double)], _ c: GraphicsContext.Shading, _ s: StrokeStyle = .init(lineWidth: 1.8, lineCap: .round, lineJoin: .round)) { var a = Path(); a.move(to: .init(x: p[0].0, y: p[0].1)); for q in p.dropFirst() { a.addLine(to: .init(x: q.0, y: q.1)) }; g.stroke(a, with: c, style: s) }
            func dot(_ x: Double, _ y: Double, _ r: Double, _ c: GraphicsContext.Shading) { g.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: c) }
            var ground = Path()
            ground.move(to: .init(x: 0, y: 56))
            if reach == .close { ground.addLine(to: .init(x: 0, y: 50)); ground.addLine(to: .init(x: 200, y: 50)) } else { ground.addLine(to: .init(x: 0, y: 52)); ground.addQuadCurve(to: .init(x: 200, y: 52), control: .init(x: 100, y: 34)) }
            ground.addLine(to: .init(x: 200, y: 56)); ground.closeSubpath()
            g.fill(ground, with: .color(.green.opacity(0.35)))
            func antenna(_ x: Double, _ foot: Double, _ top: Double) { line([(x, foot), (x, top)], ink, thin); line([(x - 4, top), (x + 4, top)], ink, thin) }
            if reach == .close {
                line([(28, 50), (28, 30), (48, 17), (68, 30), (68, 50)], ink, thin); antenna(60, 24, 10)
                let wave = StrokeStyle(lineWidth: 1.5, dash: [3, 4])
                line([(102, 40), (62, 12)], .color(Job.sensors.color), wave); line([(150, 40), (62, 12)], .color(Job.sensors.color), wave)
                dot(102, 43, 4.5, .color(Job.sensors.color))
                line([(138, 47), (138, 43), (143, 39), (157, 39), (162, 43), (162, 47), (138, 47)], ink, thin); dot(144, 48, 3, ink); dot(157, 48, 3, ink)
                return
            }
            if reach != .sight {
                var sky = Path(); sky.move(to: .init(x: 0, y: 14)); sky.addQuadCurve(to: .init(x: 200, y: 14), control: .init(x: 100, y: -2))
                g.stroke(sky, with: .color(.secondary), style: .init(lineWidth: 1.5, dash: [4, 4]))
            }
            switch reach {
            case .sight:
                let c = GraphicsContext.Shading.color(Category.aircraft.color)
                line([(60, 29), (24, 9)], c); line([(60, 29), (122, 22)], c); line([(60, 29), (168, 12)], c)
                antenna(60, 44, 29); line([(118, 43), (122, 22), (126, 43)], ink, thin)
                line([(12, 8), (36, 8)], .color(Category.satellite.color), .init(lineWidth: 3)); g.fill(Path(CGRect(x: 20, y: 4, width: 8, height: 8)), with: .color(Category.satellite.color))
                g.draw(Text(Image(systemName: "airplane")).font(.system(size: 13)).foregroundStyle(Category.aircraft.color), at: CGPoint(x: 174, y: 11))
            case .horizon:
                line([(16, 40), (58, 8), (100, 42), (142, 8), (184, 40)], .color(Category.beacon.color)); antenna(16, 49, 39); antenna(184, 49, 39)
            default:
                line([(60, 29), (24, 37)], .color(Category.ham.color)); line([(60, 29), (122, 5), (186, 40)], .color(Category.digital.color))
                antenna(60, 44, 29); antenna(24, 48, 37); antenna(186, 50, 40)
            }
        }
        .background(.blue.opacity(0.08)).accessibilityHidden(true)
    }
}
