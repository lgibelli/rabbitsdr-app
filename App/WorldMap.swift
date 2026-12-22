import AppKit
import SwiftUI

/// A map of the world with places, lines between them, and messages that fly along. Drawn by the app itself:
/// Apple's map never shows more than half the world in a low, wide window.
struct WorldMap: NSViewRepresentable {
    struct Place: Identifiable, Equatable {
        var id: String
        var latitude: Double, longitude: Double
        /// Others are drawn as a ring.
        var filled = true
        /// Only roughly where it is: drawn as a cross.
        var rough = false
        /// Where it gets crowded, only the names with the highest rank are written.
        var rank = 0.0
        /// What is written beside it, if not its id. Nothing if empty.
        var label: String?
        /// Where it is going, in degrees. It's drawn as an arrow then.
        var heading: Double?
        var color = NSColor.controlAccentColor
    }
    struct Line: Equatable {
        var from: String, to: String
        var fresh = false
        var opacity = 0.8
    }
    /// A line from a place in a direction, such as the one a VOR beacon gives. Where nobody knows how far it goes, it fades out.
    struct Ray: Equatable {
        var points: [Globe]
        var fades = false
        var label: String?
        var color = NSColor.systemGreen
    }
    /// For everything that happens once instead of being shown all the time.
    final class Remote {
        fileprivate weak var view: Canvas?
        func zoom(_ factor: Double) { view?.zoom(factor) }
        func fit() { view?.fit() }
        /// Shows messages one after the other.
        func fly(_ f: [Traffic.Flight]) { view?.fly(f) }
    }

    let places: [Place], lines: [Line]
    /// Where something has been, as pairs of latitude and longitude.
    var trails: [[(Double, Double)]] = []
    var rays: [Ray] = []
    @Binding var chosen: String?
    let remote: Remote
    /// How many windows side by side would show the whole world when everything there is lies close together.
    var closest = 24.0
    /// What the map keeps in sight while nobody has moved it, if not everything on it.
    var area: [(Double, Double)]?

    func makeNSView(context: Context) -> Canvas { let v = Canvas(); remote.view = v; return v }
    /// As large as there is room for, never more.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Canvas, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions(by: CGSize(width: 400, height: 200)) }
    func updateNSView(_ v: Canvas, context: Context) {
        remote.view = v
        v.choose = { chosen = $0 }
        v.closest = closest
        v.rays = rays
        v.show(places, lines, trails.map { MapWindow.unbroken($0.map { MapWindow.project($0.0, $0.1) }) }, chosen, area: area?.map { MapWindow.project($0.0, $0.1) })
    }

    // MARK: Drawing

    final class Canvas: NSView {
        var choose: (String?) -> Void = { _ in }
        private var places: [Place] = [], lines: [Line] = [], trails: [[CGPoint]] = [], chosen: String?
        fileprivate var rays: [Ray] = [] { didSet { if rays != oldValue { rayWays = rays.map { MapWindow.unbroken($0.points.map { MapWindow.project($0.latitude, $0.longitude) }) }; needsDisplay = true } } }
        private var rayWays: [[CGPoint]] = []
        fileprivate var closest = 24.0
        private var spots: [String: CGPoint] = [:], ways: [String: [CGPoint]] = [:], area: [CGPoint]?
        private var fitting: [CGPoint] { area ?? Array(spots.values) }
        fileprivate var camera = MapWindow()
        private var before: MapWindow?            // what was shown before one station was picked out
        private var untouched = true              // until somebody moves the map, it shows all there is
        private var glide: (from: MapWindow, to: MapWindow, start: Double)?
        private var flights: [(flight: Traffic.Flight, start: Double)] = []
        private var link: CADisplayLink?
        private let tiles = Tiles(), air = Air()

        override init(frame: NSRect) {
            super.init(frame: frame)
            clipsToBounds = true
            air.map = self; air.autoresizingMask = [.width, .height]; air.frame = bounds
            addSubview(air)
            tiles.arrived = { [weak self] in self?.needsDisplay = true }
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func setFrameSize(_ s: NSSize) {
            super.setFrameSize(s)
            guard s.width > 1, s.height > 1 else { return }
            camera.size = s; before?.size = s; glide = nil
            if untouched { camera.fit(fitting, closest: closest) }
            needsDisplay = true
        }

        func show(_ p: [Place], _ l: [Line], _ t: [[CGPoint]], _ c: String?, area a: [CGPoint]? = nil) {
            guard p != places || l != lines || t != trails || c != chosen || a != area else { return }
            area = a
            let new = c != chosen
            if p != places { spots = Dictionary(p.map { ($0.id, MapWindow.project($0.latitude, $0.longitude)) }, uniquingKeysWith: { a, _ in a }) }
            let at = Dictionary(p.map { ($0.id, ($0.latitude, $0.longitude)) }, uniquingKeysWith: { a, _ in a })
            ways = Dictionary(l.compactMap { l in at[l.from].flatMap { a in at[l.to].map { (l.from + " " + l.to, MapWindow.way(a, $0)) } } }, uniquingKeysWith: { a, _ in a })
            (places, lines, trails, chosen) = (p, l, t, c)
            if new {
                flights = []
                if c != nil {
                    if before == nil { before = camera }
                    if !spots.values.allSatisfy(camera.shows) { var to = camera; to.fit(Array(spots.values), closest: closest); move(to) }
                } else if let b = before { before = nil; move(b) }
            } else if untouched, c == nil { camera.fit(fitting, closest: closest) }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }

        override func draw(_ dirty: NSRect) {
            NSColor(srgbRed: 170 / 255, green: 211 / 255, blue: 223 / 255, alpha: 1).setFill(); bounds.fill()         // the sea on OpenStreetMap's pictures
            NSGraphicsContext.current?.imageInterpolation = .high
            tiles.draw(camera.tiles)
            NSColor.white.withAlphaComponent(0.2).setFill(); bounds.fill(using: .sourceOver)      // paler, so that the stations stand out
            for l in lines { if let w = ways[l.from + " " + l.to] { stroke(w, l.fresh ? .systemOrange : .controlAccentColor, l.fresh || chosen != nil ? 3 : 1.5, l.opacity) } }
            for t in trails where t.count > 1 { stroke(t, .controlAccentColor, 2, 0.55) }
            for (r, w) in zip(rays, rayWays) where w.count > 1 {
                for k in 1..<w.count { stroke([w[k - 1], w[k]], r.color, 3, r.fades ? 0.95 * (1 - Double(k - 1) / Double(w.count - 1)) : 0.9, .butt) }
            }
            for p in places { dot(p) }
            for (r, w) in zip(rays, rayWays) where w.count > 1 {
                guard let label = r.label else { continue }
                let c = camera.near(w[w.count / 4]), text = Self.tag(label, .black), s = text.size()
                if bounds.contains(c) { Self.write(text, in: CGRect(x: c.x + 8, y: c.y - s.height / 2 - 1, width: s.width + 6, height: s.height + 2), on: .white) }
            }
            names()
        }
        fileprivate func stroke(_ way: [CGPoint], _ color: NSColor, _ width: Double, _ opacity: Double, _ cap: NSBezierPath.LineCapStyle = .round) {
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            if !camera.goesRound { CGRect(origin: camera.at(.zero), size: .init(width: camera.scale, height: camera.scale)).clip() }
            // On a map of the whole world, a way across the date line leaves on one side and comes back on the other.
            for shift in camera.shifts(of: way) {
                let path = NSBezierPath()
                for (k, p) in way.enumerated() { let q = camera.at(.init(x: p.x + shift, y: p.y)); if k == 0 { path.move(to: q) } else { path.line(to: q) } }
                path.lineWidth = width; path.lineCapStyle = cap; path.lineJoinStyle = .round
                color.withAlphaComponent(opacity).setStroke(); path.stroke()
            }
        }
        private func dot(_ p: Place) {
            let c = camera.near(spots[p.id]!), r = p.id == chosen ? 7.5 : 5
            if let h = p.heading { return arrow(c, h, r * 1.7, p.color) }
            if p.rough { return cross(c, r, p.color.withAlphaComponent(p.filled ? 1 : 0.55)) }
            func circle(_ r: Double) -> NSBezierPath { NSBezierPath(ovalIn: .init(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
            NSColor.white.setFill(); circle(r + 1.5).fill()
            p.color.set()
            if p.filled { circle(r).fill() } else { let ring = circle(r - 1); ring.lineWidth = 2; ring.stroke() }
        }
        private func cross(_ c: CGPoint, _ r: Double, _ color: NSColor) {
            let path = NSBezierPath()
            path.move(to: .init(x: c.x - r, y: c.y - r)); path.line(to: .init(x: c.x + r, y: c.y + r))
            path.move(to: .init(x: c.x - r, y: c.y + r)); path.line(to: .init(x: c.x + r, y: c.y - r))
            path.lineCapStyle = .round
            path.lineWidth = 5; NSColor.white.setStroke(); path.stroke()
            path.lineWidth = 2.5; color.setStroke(); path.stroke()
        }
        private func arrow(_ c: CGPoint, _ degrees: Double, _ r: Double, _ color: NSColor) {
            let a = degrees * .pi / 180, path = NSBezierPath()
            for (k, (along, aside)) in [(1.0, 0.0), (-0.8, 0.72), (-0.45, 0), (-0.8, -0.72)].enumerated() {
                let p = CGPoint(x: c.x + r * (along * sin(a) + aside * cos(a)), y: c.y - r * (along * cos(a) - aside * sin(a)))
                if k == 0 { path.move(to: p) } else { path.line(to: p) }
            }
            path.close(); path.lineWidth = 3; path.lineJoinStyle = .round
            NSColor.white.setStroke(); path.stroke(); color.setFill(); path.fill()
        }
        private func names() {
            var taken = spots.values.map { p in let c = camera.near(p); return CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12) }       // names don't cover stations
            for p in places.sorted(by: { ($0.id == chosen ? 1 : 0, $0.rank, $0.id) > ($1.id == chosen ? 1 : 0, $1.rank, $1.id) }) {
                let c = camera.near(spots[p.id]!), text = Self.tag(p.label ?? p.id, .black), s = text.size()
                guard bounds.contains(c), p.label != "" else { continue }
                // To the right, or wherever else there is room.
                let w = s.width + 6, h = s.height + 2
                let boxes = [(c.x + 9, c.y - h / 2), (c.x - 9 - w, c.y - h / 2), (c.x - w / 2, c.y - 9 - h), (c.x - w / 2, c.y + 9)].map { CGRect(x: $0.0, y: $0.1, width: w, height: h) }
                guard let box = boxes.first(where: { b in bounds.contains(b) && !taken.contains { $0.intersects(b) } }) else { continue }
                taken.append(box)
                Self.write(text, in: box, on: .white)
            }
        }
        fileprivate static func tag(_ s: String, _ color: NSColor) -> NSAttributedString { .init(string: s, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: color]) }
        fileprivate static func write(_ text: NSAttributedString, in box: CGRect, on color: NSColor) {
            color.withAlphaComponent(color.alphaComponent * 0.85).setFill(); NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
            text.draw(at: .init(x: box.minX + 3, y: box.minY + 1))
        }

        // MARK: Moving

        func zoom(_ factor: Double) { var to = glide?.to ?? camera; to.zoom(factor, at: .init(x: bounds.midX, y: bounds.midY)); untouched = false; move(to) }
        func fit() { guard !spots.isEmpty else { return }; untouched = chosen == nil; var to = camera; to.fit(Array(spots.values), closest: closest); move(to) }
        private func touch(_ change: (inout MapWindow) -> Void) { untouched = false; glide = nil; change(&camera); needsDisplay = true; air.needsDisplay = true; window?.invalidateCursorRects(for: self) }
        private func move(_ to: MapWindow) {
            guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { camera = to; needsDisplay = true; return }
            var to = to
            if to.goesRound { to.x += (camera.x - to.x).rounded() }        // the shorter way, also across the date line
            glide = (camera, to, CACurrentMediaTime()); run()
        }

        // Two fingers move the map and pinching zooms, as everywhere on a Mac. A mouse wheel can't pinch, so it zooms.
        override func scrollWheel(with e: NSEvent) {
            if e.hasPreciseScrollingDeltas, !e.modifierFlags.contains(.command) { touch { $0.move(e.scrollingDeltaX, e.scrollingDeltaY) } }
            else { let p = convert(e.locationInWindow, from: nil), d = e.scrollingDeltaY; touch { $0.zoom(pow(e.hasPreciseScrollingDeltas ? 1.01 : 1.2, max(-5, min(5, d))), at: p) } }
        }
        override func magnify(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); touch { $0.zoom(1 + e.magnification, at: p) } }
        private var dragged = 0.0
        override func mouseDown(with e: NSEvent) { dragged = 0 }
        override func mouseDragged(with e: NSEvent) {
            dragged += abs(e.deltaX) + abs(e.deltaY)
            if dragged > 3 { touch { $0.move(e.deltaX, e.deltaY) } }
        }
        /// Dots are small and often close together, so the nearest one counts. A click beside all of them ends the choice.
        override func mouseUp(with e: NSEvent) {
            guard dragged <= 3 else { return }
            let p = convert(e.locationInWindow, from: nil)
            if e.clickCount == 2, nearest(p) == nil { var to = camera; to.zoom(2, at: p); untouched = false; move(to); return }
            let call = nearest(p)
            if call != nil || chosen != nil { choose(call == chosen ? nil : call) }
        }
        private func nearest(_ p: CGPoint) -> String? {
            spots.map { ($0.key, hypot(camera.near($0.value).x - p.x, camera.near($0.value).y - p.y)) }.filter { $0.1 < 16 }.min { $0.1 < $1.1 }?.0
        }
        override func resetCursorRects() {
            for p in spots.values { let c = camera.near(p), r = CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16).intersection(bounds); if !r.isEmpty { addCursorRect(r, cursor: .pointingHand) } }
        }
        override func accessibilityRole() -> NSAccessibility.Role? { .group }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityLabel() -> String? { "Map with \(places.count) stations. The list of messages has the same stations." }

        // MARK: Flying

        fileprivate static let flight = 2.4, rest = 1.4
        func fly(_ f: [Traffic.Flight]) {
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window != nil else { return }
            let now = CACurrentMediaTime(), first = max(now, (flights.last?.start ?? 0) + 0.5), gap = f.count > 20 ? 0.25 : 0.6
            flights += f.enumerated().map { ($1, first + Double($0) * gap) }
            run()
        }
        private func run() { if link == nil { link = displayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common) } }
        @objc private func tick() {
            let now = CACurrentMediaTime()
            if let g = glide {
                let f = min(1, (now - g.start) / 0.45), e = f * f * (3 - 2 * f)
                camera.scale = exp(log(g.from.scale) + (log(g.to.scale) - log(g.from.scale)) * e)
                // While it zooms, the middle moves along with the size, so that nothing swings out of sight.
                let part = abs(g.to.scale / g.from.scale - 1) < 1e-6 ? e : (1 / camera.scale - 1 / g.from.scale) / (1 / g.to.scale - 1 / g.from.scale)
                camera.x = g.from.x + (g.to.x - g.from.x) * part; camera.y = g.from.y + (g.to.y - g.from.y) * part
                if f >= 1 { camera = g.to; camera.settle(); glide = nil; window?.invalidateCursorRects(for: self) }
                needsDisplay = true
            }
            flights.removeAll { now > $0.start + Self.flight + Self.rest }
            air.needsDisplay = true
            if glide == nil, flights.isEmpty || window == nil { link?.invalidate(); link = nil }
        }
        override func viewDidMoveToWindow() { if window == nil { link?.invalidate(); link = nil; flights = [] } }

        /// Everything that moves is drawn here, so that the map below needn't be drawn again each time.
        fileprivate func drawFlights(at now: Double) {
            let at = Dictionary(places.map { ($0.id, ($0.latitude, $0.longitude)) }, uniquingKeysWith: { a, _ in a })
            for (f, start) in flights where now >= start {
                guard let a = at[f.from] else { continue }
                let t = now - start, fade = min(1, max(0, (Self.flight + Self.rest - t) / 0.5))
                guard let to = f.to, let b = at[to] else {
                    // For everybody: it spreads like a ring on water.
                    for delay in [0.0, 0.7] { ring(camera.near(MapWindow.project(a.0, a.1)), (t - delay) / 1.8, 46) }
                    label(f.text, camera.near(MapWindow.project(a.0, a.1)), min(fade, t * 4)); continue
                }
                let way = MapWindow.way(a, b), p = min(1, t / Self.flight), e = p * p * (3 - 2 * p), head = Self.along(way, e)
                for k in 0..<12 {
                    let from = max(0, e - 0.3 * Double(12 - k) / 12), to = max(0, e - 0.3 * Double(11 - k) / 12)
                    if to > from { stroke([Self.along(way, from), Self.along(way, to)], .systemOrange, 4, 0.9 * Double(k + 1) / 12 * fade, .butt) }
                }
                if p >= 1 { ring(camera.near(Self.inside(head)), (t - Self.flight) / 0.9, 26) }
                let c = camera.near(Self.inside(head)), r = 6.0
                NSColor.white.withAlphaComponent(fade).setFill(); NSBezierPath(ovalIn: .init(x: c.x - r - 1.5, y: c.y - r - 1.5, width: 2 * r + 3, height: 2 * r + 3)).fill()
                NSColor.systemOrange.withAlphaComponent(fade).setFill(); NSBezierPath(ovalIn: .init(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill()
                label(f.text, c, fade)
            }
        }
        private static func inside(_ p: CGPoint) -> CGPoint { .init(x: p.x - p.x.rounded(.down), y: p.y) }
        private static func along(_ way: [CGPoint], _ f: Double) -> CGPoint {
            let at = f * Double(way.count - 1), k = min(way.count - 2, Int(at)), r = at - Double(k)
            return .init(x: way[k].x + (way[k + 1].x - way[k].x) * r, y: way[k].y + (way[k + 1].y - way[k].y) * r)
        }
        private func ring(_ c: CGPoint, _ f: Double, _ size: Double) {
            guard f > 0, f < 1 else { return }
            let r = 6 + (size - 6) * f, path = NSBezierPath(ovalIn: .init(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            path.lineWidth = 3; NSColor.systemOrange.withAlphaComponent(1 - f).setStroke(); path.stroke()
        }
        private func label(_ s: String, _ c: CGPoint, _ opacity: Double) {
            let text = Self.tag(s, .black.withAlphaComponent(opacity)), size = text.size()
            Self.write(text, in: .init(x: c.x - size.width / 2 - 3, y: c.y - 14 - size.height, width: size.width + 6, height: size.height + 2), on: NSColor(red: 1, green: 0.84, blue: 0.6, alpha: opacity))
        }
    }
    /// Lies above the map and lets clicks through.
    final class Air: NSView {
        fileprivate weak var map: Canvas?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirty: NSRect) { map?.drawFlights(at: CACurrentMediaTime()) }
    }
}

/// Says who asks, wherever the app goes online.
let userAgent = "RabbitSDR/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0") (+https://rabbitsdr.com)"

extension URLSessionConfiguration {
    /// Says which app asks and nothing more: not which languages this Mac speaks, and it takes no cookies.
    func discreet(_ more: [String: String] = [:]) -> URLSessionConfiguration {
        httpAdditionalHeaders = ["User-Agent": userAgent, "Accept-Language": "en"].merging(more) { $1 }
        httpCookieStorage = nil; httpShouldSetCookies = false; httpCookieAcceptPolicy = .never
        return self
    }
}

/// Map pictures from OpenStreetMap. Its rules: say who asks, keep what was loaded, load only what is being looked at.
final class Tiles {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default.discreet()
        c.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 300 << 20, directory: URL.cachesDirectory.appending(path: "Map"))
        return URLSession(configuration: c)
    }()
    /// Can be changed without a new version: defaults write it.salamacchine.rabbitsdr tiles "https://…/{z}/{x}/{y}.png"
    private let address = UserDefaults.standard.string(forKey: "tiles") ?? "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
    private var images: [MapWindow.Tile: CGImage] = [:], loading: [MapWindow.Tile: URLSessionDataTask] = [:], failed: [MapWindow.Tile: Date] = [:]
    private var wanted: Set<MapWindow.Tile> = [], waiting = false
    var arrived: () -> Void = {}

    func draw(_ list: [(tile: MapWindow.Tile, place: CGRect)]) {
        guard let g = NSGraphicsContext.current?.cgContext else { return }
        for (t, r) in list {
            // Until a picture has arrived, a part of a coarser one takes its place.
            var up = t, depth = 0
            while images[up] == nil, up.z > 0 { up = .init(z: up.z - 1, x: up.x / 2, y: up.y / 2); depth += 1 }
            guard let i = images[up] else { continue }
            let n = Double(1 << depth), whole = CGRect(x: r.minX - Double(t.x - up.x << depth) * r.width, y: r.minY - Double(t.y - up.y << depth) * r.height, width: r.width * n, height: r.height * n)
            g.saveGState()
            g.clip(to: r.insetBy(dx: -0.3, dy: -0.3))       // no thin lines between them
            g.translateBy(x: whole.minX, y: whole.maxY); g.scaleBy(x: 1, y: -1)
            g.draw(i, in: .init(origin: .zero, size: whole.size))
            g.restoreGState()
        }
        want(Set(list.map(\.tile)))
    }
    /// For whoever draws them in another way: what has arrived, and the part of it that shows this place, between 0 and 1.
    func image(_ t: MapWindow.Tile) -> (CGImage, part: CGRect)? {
        var up = t, depth = 0
        while images[up] == nil, up.z > 0 { up = .init(z: up.z - 1, x: up.x / 2, y: up.y / 2); depth += 1 }
        let n = 1 / Double(1 << depth)
        return images[up].map { ($0, CGRect(x: Double(t.x - up.x << depth) * n, y: Double(t.y - up.y << depth) * n, width: n, height: n)) }
    }
    func want(_ list: Set<MapWindow.Tile>) {
        wanted = list
        // Pictures passed on the way to somewhere else are never asked for.
        if !waiting { waiting = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.waiting = false; self.load() } }
    }
    private func load() {
        for (t, task) in loading where !wanted.contains(t) { task.cancel(); loading[t] = nil }
        for t in wanted where images[t] == nil && loading[t] == nil && failed[t].map({ Date().timeIntervalSince($0) > 30 }) ?? true {
            guard let url = URL(string: address.replacingOccurrences(of: "{z}", with: "\(t.z)").replacingOccurrences(of: "{x}", with: "\(t.x)").replacingOccurrences(of: "{y}", with: "\(t.y)")) else { return }
            let task = Self.session.dataTask(with: url) { data, answer, _ in
                let image = (answer as? HTTPURLResponse)?.statusCode == 200 ? data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } : nil
                DispatchQueue.main.async {
                    guard self.loading.removeValue(forKey: t) != nil else { return }
                    if let image { self.images[t] = image; self.failed[t] = nil; self.arrived() } else { self.failed[t] = Date() }
                    if self.images.count > 400 { for old in self.images.keys.filter({ !self.wanted.contains($0) && $0.z > 2 }).prefix(150) { self.images[old] = nil } }
                }
            }
            loading[t] = task
            task.resume()
        }
    }
}
