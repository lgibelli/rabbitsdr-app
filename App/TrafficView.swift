import MapKit
import SwiftUI

/// The messages, with a map of who was heard where and who talks to whom.
struct MessagesPage: View {
    @Environment(AppModel.self) private var model
    @AppStorage("map") private var showsMap = true
    @AppStorage("mapSpan") private var span = Span.hour
    @State private var band = ""
    @State private var chosen: String?
    @State private var fits = 0
    @State private var now = Date()

    enum Span: String, CaseIterable, Identifiable {
        case quarter = "Last 15 minutes", hour = "Last hour", day = "Last day", all = "Everything"
        var id: String { rawValue }
        var start: Date { switch self { case .quarter: Date(timeIntervalSinceNow: -900); case .hour: Date(timeIntervalSinceNow: -3_600); case .day: Date(timeIntervalSinceNow: -86_400); case .all: .distantPast } }
    }

    private static func band(_ m: Message) -> String { BandPlan.band(at: m.hz)?.name ?? "" }

    var body: some View {
        let start = span.start, recent = model.messages.filter { $0.time >= start }, bands = Set(recent.map(Self.band)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let wanted = { (m: Message) in band.isEmpty || Self.band(m) == band }
        let traffic = Traffic(model.messages, since: start, where: wanted)
        let list = recent.filter { m in wanted(m) && (chosen == nil || m.from == chosen || m.exchange?.from == chosen || m.exchange?.to == chosen) }
        VStack(spacing: 0) {
            HStack {
                Text(summary(traffic)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Picker("Band", selection: $band) { Text("All bands").tag(""); ForEach(bands, id: \.self) { Text($0).tag($0) } }.labelsHidden().fixedSize()
                Picker("Time", selection: $span) { ForEach(Span.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
                Toggle("Map", isOn: $showsMap).toggleStyle(.button)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            DigitalOnly().padding(.horizontal, 16).padding(.bottom, 8)
            Divider()
            if showsMap {
                VSplitView {
                    map(traffic).frame(maxWidth: .infinity, minHeight: 220, idealHeight: 420, maxHeight: .infinity)
                    MessagesView(messages: list).frame(maxWidth: .infinity, minHeight: 120, idealHeight: 240, maxHeight: .infinity)
                }
            } else { MessagesView(messages: list).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .onChange(of: band) { chosen = nil; fits += 1 }
        .onChange(of: span) { fits += 1 }
        .onChange(of: bands) { if !band.isEmpty, !bands.contains(band) { band = "" } }
        // Old stations leave and orange lines turn blue also when nothing new arrives.
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(15)); now = Date() } }
    }

    private func summary(_ t: Traffic) -> String {
        let n = t.stations.count, l = t.links.count
        if n == 0 { return t.unplaced == 0 ? "No stations yet" : "\(t.unplaced) \(t.unplaced == 1 ? "station" : "stations"), none of them said where it is" }
        return "\(n) \(n == 1 ? "station" : "stations") on the map, \(l) \(l == 1 ? "exchange" : "exchanges")" + (t.unplaced > 0 ? ". \(t.unplaced) more didn’t say where they are." : "")
    }

    private func map(_ t: Traffic) -> some View {
        TrafficMap(traffic: t, chosen: $chosen, fits: fits, now: now)
            .overlay(alignment: .topLeading) { if let c = chosen, let s = t.stations[c] { card(s, t).padding(12) } else if !t.stations.isEmpty { legend.padding(12) } }
            .overlay(alignment: .topTrailing) {
                Button("Show All Stations", systemImage: "arrow.up.left.and.arrow.down.right") { fits += 1 }.labelStyle(.iconOnly).help("Show all stations").disabled(t.stations.isEmpty)
                    .background(.background.opacity(0.85), in: .rect(cornerRadius: 6)).padding(12)
            }
            // OpenStreetMap asks for this credit, always visible, with a link to its licence.
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 8) {
                    Link("© OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    Link("Report a map issue", destination: URL(string: "https://www.openstreetmap.org/fixthemap")!)
                }
                .font(.caption).padding(.horizontal, 6).padding(.vertical, 3).background(.background.opacity(0.85), in: .rect(cornerRadius: 4))
                .padding(.trailing, 56).padding(.bottom, 6)       // beside the zoom buttons
            }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) { Capsule().fill(.orange).frame(width: 18, height: 3); Text("Just now") }
            HStack(spacing: 5) { Capsule().fill(Color.accentColor).frame(width: 18, height: 3); Text("Earlier") }
            HStack(spacing: 5) { Circle().stroke(Color.accentColor, lineWidth: 2).frame(width: 8, height: 8); Text("Called by others, not heard here") }
        }
        .font(.caption).padding(.horizontal, 8).padding(.vertical, 5).background(.background.opacity(0.85), in: .rect(cornerRadius: 6))
    }

    private func card(_ s: Traffic.Station, _ t: Traffic) -> some View {
        let partners = t.partners(of: s.call)
        return VStack(alignment: .leading, spacing: 4) {
            HStack { Text(s.call).font(.headline).textSelection(.enabled); Spacer(minLength: 12); Button("Close", systemImage: "xmark") { chosen = nil }.labelStyle(.iconOnly).buttonStyle(.borderless) }
            if let q = s.square { Text("Somewhere in locator square \(q)") } else { Text(String(format: "%.3f°, %.3f°", s.latitude, s.longitude)) }
            if let d = s.heard { Text("Heard \(ago(d))" + (s.hz.map { " on \(String(format: "%.3f", $0 / 1e6)) MHz" } ?? "") + (s.snr.map { ", \(Int($0)) dB" } ?? "")) } else { Text("Not heard here, only called by others") }
            if !partners.isEmpty { Text("In contact with \(partners.prefix(6).joined(separator: ", "))" + (partners.count > 6 ? " and \(partners.count - 6) more" : "")) }
        }
        .font(.callout).padding(12).frame(maxWidth: 280, alignment: .leading).background(.regularMaterial, in: .rect(cornerRadius: 8))
    }
}

/// Map tiles from OpenStreetMap. Its rules: say who asks, keep what was loaded, load only what is being looked at.
private final class OpenStreetMap: MKTileOverlay {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default, version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        c.httpAdditionalHeaders = ["User-Agent": "SDRSpy/\(version) (+https://sdrspy.com)"]
        c.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 300 << 20, directory: URL.cachesDirectory.appending(path: "Map"))
        return URLSession(configuration: c)
    }()
    init() {
        // Can be changed without a new version: defaults write it.salamacchine.sdrspy tiles "https://…/{z}/{x}/{y}.png"
        super.init(urlTemplate: UserDefaults.standard.string(forKey: "tiles") ?? "https://tile.openstreetmap.org/{z}/{x}/{y}.png")
        canReplaceMapContent = true
        maximumZ = 19
    }
    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        Self.session.dataTask(with: url(forTilePath: path)) { data, answer, error in
            let ok = (answer as? HTTPURLResponse)?.statusCode == 200
            result(ok ? data : nil, ok ? nil : error ?? URLError(.badServerResponse))
        }.resume()
    }
}

private struct TrafficMap: NSViewRepresentable {
    let traffic: Traffic
    @Binding var chosen: String?
    /// Whenever this changes, the map shows all stations.
    let fits: Int
    /// New exchanges stand out for a while, so the map has to be drawn again when time passes.
    let now: Date

    /// A station's dot. Its call sign is a separate annotation, so that only names give way to each other where it gets crowded.
    final class Pin: NSObject, MKAnnotation {
        @objc dynamic var coordinate: CLLocationCoordinate2D
        let call: String, isName: Bool
        var station: Traffic.Station
        init(_ s: Traffic.Station, isName: Bool) { station = s; call = s.call; self.isName = isName; coordinate = .init(latitude: s.latitude, longitude: s.longitude) }
    }

    /// A station can be clicked also while another app is in front.
    final class Map: MKMapView { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> MKMapView {
        let m = Map()
        m.delegate = context.coordinator
        m.addOverlay(OpenStreetMap(), level: .aboveLabels)
        let click = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.click))
        click.delaysPrimaryMouseButtonEvents = false
        m.addGestureRecognizer(click)
        m.isPitchEnabled = false; m.isRotateEnabled = false; m.showsCompass = false; m.showsZoomControls = true
        m.cameraZoomRange = .init(minCenterCoordinateDistance: 60_000)        // places are known to 100 km, so streets would mean nothing
        m.region = .init(center: .init(latitude: 50, longitude: 10), span: .init(latitudeDelta: 40, longitudeDelta: 60))
        return m
    }
    func updateNSView(_ m: MKMapView, context: Context) { context.coordinator.parent = self; context.coordinator.update(m) }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: TrafficMap
        /// MapKit makes geodesic lines in its own way, so they can't be given properties by a subclass.
        private struct Line { var link: Traffic.Link; let shape: MKGeodesicPolyline }
        private var pins: [String: [Pin]] = [:], lines: [String: Line] = [:], fitted = -1
        init(_ p: TrafficMap) { parent = p }

        func update(_ m: MKMapView) {
            let t = parent.traffic
            for (call, p) in pins where t.stations[call].map({ $0.latitude != p[0].station.latitude || $0.longitude != p[0].station.longitude }) ?? true { m.removeAnnotations(p); pins[call] = nil }
            for (call, s) in t.stations {
                if let p = pins[call] { p.forEach { $0.station = s } } else { let p = [Pin(s, isName: false), Pin(s, isName: true)]; pins[call] = p; m.addAnnotations(p) }
            }
            // A line starts and ends at its stations, so it goes when one of them moved.
            let links = Dictionary(uniqueKeysWithValues: t.links.prefix(400).map { ($0.id, $0) })
            for (id, l) in lines where links[id] == nil || !matches(l, t) { m.removeOverlay(l.shape); lines[id] = nil }
            for (id, l) in links {
                if lines[id] != nil { lines[id]!.link = l; continue }
                guard let a = t.stations[l.a], let b = t.stations[l.b] else { continue }
                let shape = MKGeodesicPolyline(coordinates: [.init(latitude: a.latitude, longitude: a.longitude), .init(latitude: b.latitude, longitude: b.longitude)], count: 2)
                lines[id] = Line(link: l, shape: shape)
                m.addOverlay(shape, level: .aboveLabels)
            }
            for l in lines.values { if let r = m.renderer(for: l.shape) as? MKPolylineRenderer { style(r, l.link); r.setNeedsDisplay() } }
            for p in pins.values.joined() { if let v = m.view(for: p) { style(v, p) } }
            if parent.fits != fitted, !pins.isEmpty, m.bounds.width > 100 { fitted = parent.fits; fit(m) }
        }
        private func matches(_ l: Line, _ t: Traffic) -> Bool {
            func same(_ c: CLLocationCoordinate2D, _ call: String) -> Bool { t.stations[call].map { abs($0.latitude - c.latitude) < 1e-5 && abs($0.longitude - c.longitude) < 1e-5 } ?? false }
            return same(l.shape.start, l.link.a) && same(l.shape.end, l.link.b)
        }

        private func fit(_ m: MKMapView) {
            guard m.bounds.width > 100, m.bounds.height > 100 else { return }
            let points = pins.values.map { MKMapPoint($0[0].coordinate) }, world = MKMapSize.world.width, shape = m.bounds.height / m.bounds.width
            let xs = points.map(\.x).sorted(), ys = points.map(\.y).sorted()
            // Room for the names, and never closer than some 1500 km across.
            let width = max((xs.last! - xs[0]) * 1.2, (ys.last! - ys[0]) * 1.25 / shape, world / 24)
            var middle = MKMapPoint(x: (xs[0] + xs.last!) / 2, y: (ys[0] + ys.last!) / 2)
            if width > Self.widest { middle.y = ys[ys.count / 2] }        // too high for the window, so show where most are
            show(m, middle, width, animated: m.window != nil)
        }
        /// Beyond the date line there are no OpenStreetMap tiles, so the map never shows more than the world once.
        private static let widest = MKMapSize.world.width * 0.96
        private func show(_ m: MKMapView, _ middle: MKMapPoint, _ width: Double, animated: Bool) {
            let world = MKMapSize.world.width, w = min(width, Self.widest), h = w * m.bounds.height / m.bounds.width
            let x = max(0, min(world - w, middle.x - w / 2)), y = max(0, min(world - h, middle.y - h / 2))
            m.setVisibleMapRect(.init(x: x, y: y, width: w, height: h), animated: animated)
        }
        func mapView(_ m: MKMapView, regionDidChangeAnimated animated: Bool) {
            let r = m.visibleMapRect, world = MKMapSize.world.width, slack = world * 0.01
            guard r.width > Self.widest + slack || r.minX < -slack || r.maxX > world + slack else { return }
            DispatchQueue.main.async { self.show(m, .init(x: r.midX, y: r.midY), r.width, animated: false) }
        }

        private func isBeside(_ call: String) -> Bool { parent.chosen.map { c in c == call || parent.traffic.links.contains { $0.a == c && $0.b == call || $0.b == c && $0.a == call } } ?? true }
        private static let fresh = 45.0
        private func style(_ r: MKPolylineRenderer, _ l: Traffic.Link) {
            let age = parent.now.timeIntervalSince(l.last), new = age < Self.fresh
            let chosen = parent.chosen.map { l.a == $0 || l.b == $0 }
            r.strokeColor = new ? .systemOrange : .controlAccentColor
            r.lineWidth = new || chosen == true ? 3 : 1.5
            r.alpha = chosen == false ? 0.08 : new || chosen == true ? 0.95 : max(0.3, 0.8 - age / 7_200)
        }
        private func style(_ v: MKAnnotationView, _ p: Pin) {
            let shown = isBeside(p.call)
            if p.isName {
                v.alphaValue = shown ? 1 : 0
                v.displayPriority = parent.chosen != nil && shown ? .required : .init(Float(max(1, 900 - (p.station.heard.map { Date().timeIntervalSince($0) / 60 } ?? 800))))
            } else {
                v.alphaValue = shown ? 1 : 0.25
                (v as? Dot)?.look(heard: p.station.heard != nil, chosen: parent.chosen == p.call)
            }
        }

        func mapView(_ m: MKMapView, rendererFor o: MKOverlay) -> MKOverlayRenderer {
            if let t = o as? MKTileOverlay { let r = MKTileOverlayRenderer(tileOverlay: t); r.alpha = 0.75; return r }
            guard let shape = o as? MKGeodesicPolyline, let l = lines.values.first(where: { $0.shape === shape }) else { return MKOverlayRenderer(overlay: o) }
            let r = MKPolylineRenderer(polyline: shape)
            r.lineCap = .round
            style(r, l.link)
            return r
        }
        func mapView(_ m: MKMapView, viewFor a: MKAnnotation) -> MKAnnotationView? {
            guard let p = a as? Pin else { return nil }
            let id = p.isName ? "name" : "dot"
            let v = m.dequeueReusableAnnotationView(withIdentifier: id) ?? (p.isName ? Name(annotation: a, reuseIdentifier: id) : Dot(annotation: a, reuseIdentifier: id))
            v.annotation = a
            (v as? Name)?.write(p.call)
            style(v, p)
            return v
        }
        /// Dots are small and often close together, so the nearest one counts. A click beside all of them ends the choice.
        @objc func click(_ g: NSClickGestureRecognizer) {
            guard let m = g.view as? MKMapView else { return }
            let p = g.location(in: m)
            let near = pins.map { (call: $0.key, at: m.convert($0.value[0].coordinate, toPointTo: m)) }.map { ($0.call, hypot($0.at.x - p.x, $0.at.y - p.y)) }.min { $0.1 < $1.1 }
            let call = near.flatMap { $0.1 < 16 ? $0.0 : nil }
            parent.chosen = call == parent.chosen ? nil : call
        }
    }

    /// Filled if the station was heard, a ring if it was only called by others.
    final class Dot: MKAnnotationView {
        override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
            super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
            collisionMode = .none; displayPriority = .required; zPriority = .max
            isEnabled = false
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }      // clicks are taken care of by the map
        required init?(coder: NSCoder) { fatalError() }
        func look(heard: Bool, chosen: Bool) {
            let d = chosen ? 15.0 : 10
            image = NSImage(size: .init(width: d + 4, height: d + 4), flipped: false) { r in
                let c = NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2))
                NSColor.white.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)).fill()
                NSColor.controlAccentColor.set()
                if heard { c.fill() } else { c.lineWidth = 2; NSBezierPath(ovalIn: r.insetBy(dx: 3, dy: 3)).stroke() }
                return true
            }
            toolTip = (annotation as? Pin).map { p in [p.call, p.station.square].compactMap { $0 }.joined(separator: ", ") }
            setAccessibilityLabel((annotation as? Pin)?.call)
        }
    }
    final class Name: MKAnnotationView {
        override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
            super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
            collisionMode = .rectangle
            isEnabled = false
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        required init?(coder: NSCoder) { fatalError() }
        func write(_ call: String) {
            let text = NSAttributedString(string: call, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.black]), s = text.size()
            image = NSImage(size: .init(width: ceil(s.width) + 6, height: ceil(s.height) + 2), flipped: false) { r in
                NSColor.white.withAlphaComponent(0.8).setFill(); NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
                text.draw(at: .init(x: 3, y: 1))
                return true
            }
            centerOffset = .init(x: ceil(s.width) / 2 + 12, y: 0)
        }
    }
}

private extension MKPolyline {
    /// A geodesic line has many points; these are the two it was made from.
    var start: CLLocationCoordinate2D { points()[0].coordinate }
    var end: CLLocationCoordinate2D { points()[pointCount - 1].coordinate }
}
