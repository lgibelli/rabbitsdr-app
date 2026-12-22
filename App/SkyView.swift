import AppKit
import SwiftUI

/// The page about satellites: a globe with those that can be received, where they are from here, when the weather
/// satellites pass, and what was received of them.
struct SatellitePage: View {
    enum Part: String, CaseIterable { case sky = "In the Sky", pictures = "Pictures", signals = "Signals" }
    @Environment(AppModel.self) private var model
    @AppStorage("skyOnlyUp") private var onlyUp = false
    @AppStorage("satellitesPart") private var part = Part.sky
    @State private var chosen: Int?
    @State private var show: GlobeView.Show?
    /// No room for the list beside the globe: it goes below.
    @State private var stacks = false

    private var words: (String, HowItWorks) {
        switch part {
        case .sky: ("Where they are right now, and when weather satellites pass over you.", .orbits)
        case .pictures: ("Weather satellites send what they see to anybody who listens. The app keeps the pictures.", .weatherSatellite)
        case .signals: ("What was received in the bands for satellites.", .orbits)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(Subject.satellites.title, words.0, about: words.1) {
                PartPicker(part: $part) { p in p == .sky ? 0 : p == .signals ? model.listed(Choice(subject: .satellites)).count : model.recordings.count { $0.kind == .picture && $0.category == .satellite } }
            }
            Divider()
            switch part {
            case .sky:
                (stacks ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
                    GlobeView(sky: model.sky, place: model.place, onlyUp: onlyUp, chosen: $chosen, show: $show)
                        .overlay(alignment: .bottomLeading) { credit }
                        .frame(minWidth: 260, maxWidth: .infinity, minHeight: 120, maxHeight: .infinity)
                    Divider()
                    SkyList(onlyUp: $onlyUp, chosen: $chosen, show: $show).frame(minWidth: 280, idealWidth: 400, maxWidth: stacks ? .infinity : 400, minHeight: 120)
                }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 250, maxHeight: .infinity)
                .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { stacks = $0 }
                Divider()
                PassesView { p in
                    guard let f = model.sky.first(where: { $0.satellite.name == p.satellite }) else { return }
                    chosen = f.id; show = .init(satellite: f.id, pass: p)
                }
            case .pictures: SatellitePictures()
            case .signals: SignalsView(Choice(subject: .satellites))
            }
        }
    }
    private var credit: some View {
        // OpenStreetMap asks for this credit, always visible, with a link to its licence.
        Link("© OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
            .font(.caption).foregroundStyle(.white.opacity(0.75)).padding(8)
    }
}

/// Each satellite with its numbers: how high, in which direction, how far, on which frequency.
private struct SkyList: View {
    @Environment(AppModel.self) private var model
    @Binding var onlyUp: Bool
    @Binding var chosen: Int?
    @Binding var show: GlobeView.Show?
    @State private var passes: [Int: [Pass]] = [:]

    private struct Row: Identifiable { var flying: Flying, view: Flying.View, next: Pass?; var id: Int { flying.id } }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { time in
            let all = rows(time.date), up = all.filter(\.view.isUp)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Picker("Show", selection: $onlyUp) { Text("All \(all.count)").tag(false); Text("Above you now: \(up.count)").tag(true) }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .help("Above you means at least \(Int(Pass.horizon))° above the horizon. Lower down, houses, trees and hills are in the way.")
                    InfoButton(about: .orbits)
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Divider()
                if onlyUp, up.isEmpty {
                    ContentUnavailableView("None above you right now", systemImage: "globe.europe.africa",
                                           description: Text(all.first.flatMap { r in r.next.map { "Next is \(r.flying.satellite.name) at \($0.begins)." } } ?? ""))
                } else {
                    ScrollViewReader { list in
                        ScrollView { LazyVStack(spacing: 0) { ForEach(onlyUp ? up : all) { r in VStack(spacing: 0) { row(r, time.date); Divider() }.id(r.id) } } }
                            .onChange(of: chosen) { _, new in if let new { withAnimation { list.scrollTo(new) } } }
                    }
                }
            }
        }
        .task(id: "\(model.sky.map(\.orbit.epoch)) \(model.place.map { "\($0.latitude) \($0.longitude)" } ?? "")") { while !Task.isCancelled { await work(); try? await Task.sleep(for: .seconds(60)) } }
    }

    /// Those above the horizon first, then whichever comes next.
    private func rows(_ now: Date) -> [Row] {
        guard let place = model.place else { return [] }
        return model.sky.map { f in Row(flying: f, view: f.view(from: place, now), next: passes[f.id]?.first { $0.sets > now }) }
            .sorted { a, b in
                if a.view.isUp != b.view.isUp { return a.view.isUp }
                return a.view.isUp ? a.view.height > b.view.height : (a.next?.rises ?? .distantFuture, a.id) < (b.next?.rises ?? .distantFuture, b.id)
            }
    }
    private func work() async {
        guard let place = model.place else { return }
        let sky = model.sky, now = Date()
        let found = await Task.detached { Dictionary(uniqueKeysWithValues: sky.map { ($0.id, $0.passes(over: place, after: now)) }) }.value
        passes = found
    }

    private func row(_ r: Row, _ now: Date) -> some View {
        let s = r.flying.satellite, main = s.sends[0], open = chosen == s.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle().fill(s.isWeather ? Category.satellite.color : .cyan).frame(width: 8, height: 8).opacity(r.view.isUp ? 1 : 0.4)
                        Text(s.name).fontWeight(.semibold)
                    }
                    Text("\(frequency(main.hz)) MHz").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    if r.view.isUp {
                        Text("\(Int(r.view.height.rounded()))° high, \(Compass.name(r.view.direction))").fontWeight(.semibold).monospacedDigit()
                        Text("\(Int(r.view.distance.rounded()).formatted()) km away" + (r.next.map { $0.rises <= now ? ", until \(moment($0.sets))" : "" } ?? "")).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    } else {
                        Text(r.next.map { "\($0.begins) to \(moment($0.sets))" } ?? "Not within a day").monospacedDigit()
                        Text(r.next?.peak ?? "Below the horizon").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            if open { details(r) }
        }
        .padding(.horizontal, 12).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
        .background(open ? AnyShapeStyle(.selection.opacity(0.25)) : AnyShapeStyle(.clear)).contentShape(.rect)
        .onTapGesture { chosen = open ? nil : s.id }
        .accessibilityElement(children: .contain).accessibilityAddTraits(open ? [.isButton, .isSelected] : .isButton)
    }

    private func details(_ r: Row) -> some View {
        let s = r.flying.satellite
        return VStack(alignment: .leading, spacing: 8) {
            Text(s.about).fixedSize(horizontal: false, vertical: true)
            ForEach(s.sends, id: \.khz) { d in
                let here = r.view.isUp ? r.view.heard(d.hz) : d.hz
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(frequency(d.hz)) MHz").monospacedDigit().fontWeight(.medium)
                        Text(d.what).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if r.view.isUp, abs(here - d.hz) >= 100 {
                            Text("Heard at \(frequency(here)) MHz now, because it \(r.view.approach > 0 ? "comes towards you" : "flies away").").font(.callout).monospacedDigit().foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    if d.mode != .lrpt {
                        Button("Tune In", systemImage: "antenna.radiowaves.left.and.right") { model.listen(hz: (here / 100).rounded() * 100, mode: d.mode) }
                            .disabled(!model.running || !model.receiver.covers(d.hz))
                            .help(model.receiver.covers(d.hz) ? "Go there and listen. There is something to hear only while the satellite is above you and somebody uses it." : "Your receiver doesn’t reach this frequency. An RTL-SDR does.")
                    }
                }
            }
            HStack {
                if let p = r.next { Button("Show This Pass", systemImage: "play.fill") { show = .init(satellite: s.id, pass: p) }.help("Watch on the globe how it passes") }
                Text("Catalogue number \(String(s.number))").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 14).padding(.bottom, 4)
    }
    private func frequency(_ hz: Double) -> String { String(format: "%.3f", hz / 1e6) }
}

/// The Earth from far away, with satellites around it. Drag to turn it, pinch to come closer.
struct GlobeView: NSViewRepresentable {
    /// A pass to be shown in some seconds instead of minutes.
    struct Show: Equatable { var satellite: Int, pass: Pass, asked = Date() }

    let sky: [Flying], place: Globe?, onlyUp: Bool
    @Binding var chosen: Int?
    @Binding var show: Show?

    func makeNSView(context: Context) -> Canvas { Canvas() }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Canvas, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 300)) }
    func updateNSView(_ v: Canvas, context: Context) {
        v.choose = { chosen = $0 }
        v.finished = { show = nil }
        v.update(sky, place, onlyUp, chosen, show)
    }

    final class Canvas: NSView {
        var choose: (Int?) -> Void = { _ in }, finished: () -> Void = {}
        private var sky: [Flying] = [], place: Globe?, onlyUp = false, chosen: Int?, show: Show?
        private var camera = GlobeCamera(), untouched = true
        private var glide: (from: GlobeCamera, to: GlobeCamera, start: Double)?, began = 0.0
        private let tiles = Tiles()
        private var map: [UInt32] = [], earth: CGImage?, drawn: (camera: GlobeCamera, sun: SIMD3<Double>)?
        private var link: CADisplayLink?, clock: Timer?
        private var spots: [Int: CGPoint] = [:]

        /// The web map in 64 pictures is as fine as the globe is drawn.
        private static let zoom = 3, side = 256 << zoom
        private static let long = 12.0, rest = 2.5, before = 150.0

        override init(frame: NSRect) {
            super.init(frame: frame)
            clipsToBounds = true
            tiles.arrived = { [weak self] in self?.map = []; self?.needsDisplay = true }
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); camera.size = s; glide = nil; needsDisplay = true }
        private var home: GlobeCamera { var c = GlobeCamera(); c.size = bounds.size; if let place { c.latitude = place.latitude * 0.75; c.longitude = place.longitude }; return c }

        func update(_ s: [Flying], _ p: Globe?, _ up: Bool, _ c: Int?, _ w: Show?) {
            let moved = p != place
            (sky, place, onlyUp) = (s, p, up)
            if moved, untouched { camera = home }
            if c != chosen {
                chosen = c
                // Whatever was picked has to be in sight.
                if w == nil, let f = sky.first(where: { $0.id == c }) {
                    let at = f.over(Date()), l = GlobeCamera.place(at)
                    if camera.at(at / (at * at).sum().squareRoot()).hidden { var to = camera; to.latitude = l.latitude * 0.6; to.longitude = l.longitude; go(to) }
                }
            }
            if w != show {
                show = w
                if w != nil { began = CACurrentMediaTime(); var to = home; to.zoom = 1.7; if let place { to.latitude = place.latitude }; go(to); run() }
            }
            needsDisplay = true
        }

        // MARK: Time

        /// Now, or a moment of the pass being shown.
        private var time: Date {
            guard let show else { return Date() }
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return show.pass.top }
            let a = show.pass.rises.addingTimeInterval(-Self.before), b = show.pass.sets.addingTimeInterval(Self.before)
            return a.addingTimeInterval(b.timeIntervalSince(a) * min(1, (CACurrentMediaTime() - began) / Self.long))
        }
        private func go(_ to: GlobeCamera) {
            guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { camera = to; needsDisplay = true; return }
            glide = (camera, to, CACurrentMediaTime()); run()
        }
        private func run() { if link == nil, window != nil { link = displayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common) } }
        @objc private func tick() {
            let now = CACurrentMediaTime()
            if let g = glide {
                let f = min(1, (now - g.start) / 0.7)
                camera = g.from.towards(g.to, f * f * (3 - 2 * f)); camera.size = bounds.size
                if f >= 1 { glide = nil }
            }
            if show != nil, now - began > Self.long + Self.rest { show = nil; finished(); go(home) }
            needsDisplay = true
            if glide == nil, show == nil { link?.invalidate(); link = nil }
        }
        override func viewDidMoveToWindow() {
            link?.invalidate(); link = nil; clock?.invalidate(); clock = nil
            guard window != nil else { return }
            clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.needsDisplay = true }
        }

        // MARK: Drawing

        private func draw(theEarthAt time: Date) {
            let sun = GlobeCamera.sun(time)
            if map.isEmpty { map = makeMap(); earth = nil }
            // Only the side that's being looked at is loaded.
            let n = 1 << Self.zoom
            tiles.want(Set((0..<n).flatMap { y in (0..<n).compactMap { x -> MapWindow.Tile? in
                let v = GlobeCamera.vector(atan(sinh(.pi * (1 - 2 * (Double(y) + 0.5) / Double(n)))) * 180 / .pi, (Double(x) + 0.5) / Double(n) * 360 - 180)
                return (v * camera.axes.near).sum() > -0.35 ? .init(z: Self.zoom, x: x, y: y) : nil
            } }))
            let turned = drawn.map { ($0.sun * sun).sum() < 0.99999 || $0.camera != camera } ?? true
            if earth == nil || turned {
                // While it moves, half as fine is enough.
                let scale = window?.backingScaleFactor ?? 2
                earth = camera.picture(of: map, side: Self.side, scale: glide != nil || dragging ? max(1, scale / 2) : scale, sun: sun); drawn = (camera, sun)
            }
            if let earth, let g = NSGraphicsContext.current?.cgContext {
                g.saveGState(); g.translateBy(x: 0, y: bounds.height); g.scaleBy(x: 1, y: -1); g.draw(earth, in: bounds); g.restoreGState()
            }
        }
        private func makeMap() -> [UInt32] {
            let side = Self.side, n = 1 << Self.zoom
            var out = [UInt32](repeating: 0xFF_AA_D3_DF, count: side * side)        // the sea on OpenStreetMap's pictures
            out.withUnsafeMutableBytes { b in
                guard let g = CGContext(data: b.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 4 * side, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
                for y in 0..<n { for x in 0..<n {
                    guard let (image, part) = tiles.image(.init(z: Self.zoom, x: x, y: y)) else { continue }
                    let w = Double(image.width), piece = image.cropping(to: CGRect(x: part.minX * w, y: part.minY * w, width: part.width * w, height: part.height * w)) ?? image
                    g.draw(piece, in: CGRect(x: x * 256, y: side - (y + 1) * 256, width: 256, height: 256))
                } }
            }
            return out
        }

        override func draw(_ dirty: NSRect) {
            let time = time
            NSGradient(starting: NSColor(srgbRed: 0.02, green: 0.04, blue: 0.10, alpha: 1), ending: NSColor(srgbRed: 0.05, green: 0.09, blue: 0.19, alpha: 1))?.draw(in: bounds, angle: 90)
            // Air: a thin glow around the Earth.
            let m = camera.middle, r = camera.radius
            if let g = NSGraphicsContext.current?.cgContext, let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [NSColor(srgbRed: 0.45, green: 0.7, blue: 1, alpha: 0.55).cgColor, NSColor(srgbRed: 0.3, green: 0.6, blue: 1, alpha: 0).cgColor] as CFArray, locations: nil) {
                g.drawRadialGradient(glow, startCenter: m, startRadius: r * 0.99, endCenter: m, endRadius: r * 1.06, options: [])
            }
            draw(theEarthAt: time)

            let here = place.map { GlobeCamera.vector($0.latitude, $0.longitude) }
            spots = [:]
            var names: [(text: String, at: CGPoint, strong: Bool, color: NSColor)] = []
            for f in sky {
                let picked = f.id == chosen, p = f.over(time), view = place.map { f.view(from: $0, time) }, up = view?.isUp == true
                guard picked || !onlyUp || up else { continue }
                let color = f.satellite.isWeather ? NSColor(Category.satellite.color) : NSColor(srgbRed: 0.45, green: 0.9, blue: 1, alpha: 1)
                if picked { track(f, time, color); area(p, color) } else { path(f, time, -420, 0, color, 1.5, fading: true) }
                let (c, hidden) = camera.at(p)
                guard !hidden else { continue }
                if up, let here { let a = camera.at(here); if !a.hidden { line([a.point, c], color, 1, 0.9) } }
                let size = up || picked ? 5.0 : 3.5
                dot(c, size, color.withAlphaComponent(up || picked ? 1 : 0.75))
                spots[f.id] = c
                names.append((f.satellite.name + (up && view != nil ? "  \(Int(view!.height.rounded()))°" : ""), c, up || picked, color))
            }
            if let here { let (c, hidden) = camera.at(here); if !hidden { NSColor.white.setFill(); circle(c, 5.5).fill(); NSColor.controlAccentColor.setFill(); circle(c, 4).fill(); names.append(("You", c, true, .white)) } }
            write(names)
            if show != nil { title(time) }
        }
        private func circle(_ c: CGPoint, _ r: Double) -> NSBezierPath { NSBezierPath(ovalIn: .init(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
        private func dot(_ c: CGPoint, _ r: Double, _ color: NSColor) {
            NSColor.black.withAlphaComponent(0.5).setFill(); circle(c, r + 1.5).fill()
            color.setFill(); circle(c, r).fill()
        }
        private func line(_ points: [CGPoint], _ color: NSColor, _ width: Double, _ opacity: Double) {
            guard points.count > 1 else { return }
            let p = NSBezierPath(); p.move(to: points[0]); points.dropFirst().forEach { p.line(to: $0) }
            p.lineWidth = width; p.lineJoinStyle = .round; p.lineCapStyle = .round; color.withAlphaComponent(opacity).setStroke(); p.stroke()
        }
        /// Where it has been or will be, as seen from the ground that turns below it.
        private func path(_ f: Flying, _ time: Date, _ from: Double, _ to: Double, _ color: NSColor, _ width: Double, fading: Bool = false, opacity: Double = 0.9) {
            var piece: [CGPoint] = []
            for s in stride(from: from, through: to, by: 20) {
                let (c, hidden) = camera.at(f.over(time.addingTimeInterval(s)))
                if hidden { if !fading { line(piece, color, width, opacity) }; piece = []; continue }
                if fading, let last = piece.last { line([last, c], color, width, opacity * 0.6 * (s - from) / (to - from)) }
                piece.append(c)
            }
            if !fading { line(piece, color, width, opacity) }
        }
        /// One round, and thicker where it's above the horizon here.
        private func track(_ f: Flying, _ time: Date, _ color: NSColor) {
            path(f, time, -600, 5_400, .white, 1, opacity: 0.45)
            guard let place else { return }
            var from: Double?
            for s in stride(from: -600.0, through: 5_420, by: 20) {
                let up = s <= 5_400 && f.view(from: place, time.addingTimeInterval(s)).isUp
                if up, from == nil { from = s }
                if !up, let a = from { path(f, time, a, s - 20, color, 3); from = nil }
            }
        }
        /// The part of the Earth that can receive it now.
        private func area(_ p: SIMD3<Double>, _ color: NSColor) {
            let ring = GlobeCamera.reach(of: p).map { camera.at($0) }
            var piece: [CGPoint] = []
            for (c, hidden) in ring { if hidden { line(piece, color, 1.5, 0.9); piece = [] } else { piece.append(c) } }
            line(piece, color, 1.5, 0.9)
            guard !ring.contains(where: \.hidden) else { return }
            let path = NSBezierPath(); path.move(to: ring[0].point); ring.dropFirst().forEach { path.line(to: $0.point) }; path.close()
            color.withAlphaComponent(0.14).setFill(); path.fill()
        }
        private func write(_ names: [(text: String, at: CGPoint, strong: Bool, color: NSColor)]) {
            var taken = names.map { CGRect(x: $0.at.x - 6, y: $0.at.y - 6, width: 12, height: 12) }
            for n in names.filter(\.strong) + names.filter({ !$0.strong }) {
                let shadow = NSShadow(); shadow.shadowColor = .black; shadow.shadowBlurRadius = 3
                let text = NSAttributedString(string: n.text, attributes: [.font: NSFont.systemFont(ofSize: n.strong ? 12 : 10, weight: n.strong ? .semibold : .regular), .foregroundColor: n.strong ? .white : NSColor.white.withAlphaComponent(0.75), .shadow: shadow])
                let s = text.size()
                let boxes = [(n.at.x + 9, n.at.y - s.height / 2), (n.at.x - 9 - s.width, n.at.y - s.height / 2), (n.at.x - s.width / 2, n.at.y - 9 - s.height), (n.at.x - s.width / 2, n.at.y + 9)].map { CGRect(x: $0.0, y: $0.1, width: s.width, height: s.height) }
                guard let box = boxes.first(where: { b in bounds.contains(b) && !taken.contains { $0.intersects(b) } }) else { continue }
                taken.append(box); text.draw(at: box.origin)
            }
        }
        private func title(_ time: Date) {
            let s = NSAttributedString(string: time.formatted(.dateTime.weekday().hour().minute()), attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold), .foregroundColor: NSColor.white])
            s.draw(at: .init(x: 14, y: 10))
        }

        // MARK: Turning

        private var dragging = false, dragged = 0.0
        private func touch(_ change: (inout GlobeCamera) -> Void) { untouched = false; glide = nil; change(&camera); needsDisplay = true }
        override func mouseDown(with e: NSEvent) { dragged = 0 }
        override func mouseDragged(with e: NSEvent) {
            dragged += abs(e.deltaX) + abs(e.deltaY)
            if dragged > 3 { dragging = true; touch { $0.turn(e.deltaX, e.deltaY) } }
        }
        override func mouseUp(with e: NSEvent) {
            if dragging { dragging = false; drawn = nil; needsDisplay = true; return }
            if e.clickCount == 2 { untouched = true; return go(home) }
            let p = convert(e.locationInWindow, from: nil)
            let near = spots.map { ($0.key, hypot($0.value.x - p.x, $0.value.y - p.y)) }.filter { $0.1 < 16 }.min { $0.1 < $1.1 }?.0
            if near != nil || chosen != nil { choose(near == chosen ? nil : near) }
        }
        override func scrollWheel(with e: NSEvent) {
            if e.hasPreciseScrollingDeltas, !e.modifierFlags.contains(.command) { touch { $0.turn(e.scrollingDeltaX, e.scrollingDeltaY) } }
            else { touch { $0.magnify(pow(e.hasPreciseScrollingDeltas ? 1.01 : 1.1, max(-5, min(5, e.scrollingDeltaY)))) } }
        }
        override func magnify(with e: NSEvent) { touch { $0.magnify(1 + e.magnification) } }
        override func accessibilityRole() -> NSAccessibility.Role? { .image }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityLabel() -> String? { "Globe with \(sky.count) satellites. The list beside it has the same ones." }
    }
}
