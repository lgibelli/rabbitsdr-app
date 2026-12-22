import SwiftUI

/// Looks planes up on the internet: only the plane that somebody opens, and only when that is switched on in Settings.
/// What the services answer, also that they don't know a plane, is kept in memory for an hour and asked again after.
@MainActor @Observable
final class PlaneLookup {
    enum State: Equatable { case looking, found(PlaneFacts), unknown, failed }
    private(set) var states: [String: State] = [:]
    @ObservationIgnored private var asked: [String: Date] = [:]
    static let keep: TimeInterval = 3_600

    /// Without a cache on disk: the services ask that their answers and photos aren't stored.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral.discreet(["Accept": "application/json"])
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    /// A plane flies under another call sign on its next flight, with another route.
    static func key(_ c: Craft) -> String { c.id.uppercased() + "/" + call(c) }
    private static func call(_ c: Craft) -> String { (c.name ?? "").uppercased().filter { $0.isLetter || $0.isNumber } }

    func state(of c: Craft) -> State? { states[Self.key(c)] }

    func lookUp(_ c: Craft) {
        let k = Self.key(c), now = Date()
        for (old, t) in asked where now.timeIntervalSince(t) > Self.keep { asked[old] = nil; states[old] = nil }
        guard c.kind == .plane, asked[k] == nil, c.id.range(of: "^[0-9A-Fa-f]{6}$", options: .regularExpression) != nil else { return }
        asked[k] = now
        states[k] = .looking
        let hex = c.id.uppercased(), call = Self.call(c)
        Task {
            let (s, isWhole) = await Self.facts(hex: hex, call: call.isEmpty ? nil : call)
            states[k] = s
            // Without an answer from each of them, try again in five minutes rather than in an hour.
            if !isWhole { asked[k] = Date(timeIntervalSinceNow: 300 - Self.keep) }
        }
    }

    private nonisolated static func facts(hex: String, call: String?) async -> (State, isWhole: Bool) {
        async let main = adsbdb(hex: hex, call: call)
        async let pictures = get("https://api.planespotters.net/pub/photos/hex/\(hex)")
        var f = PlaneFacts(), isWhole = true
        if let (data, status) = await main { if status == 200, let a = data.flatMap(PlaneFacts.adsbdb) { f.fill(from: a) } } else { isWhole = false }
        if f.registration == nil || f.type == nil {
            if let (data, status) = await get("https://api.adsb.lol/v2/hex/\(hex)") {
                if status == 200, let l = data.flatMap({ PlaneFacts.adsbLol($0, hex: hex) }) { f.fill(from: l) }
            } else { isWhole = false }
        }
        if let (data, status) = await pictures {
            if status == 200 { f.photo = data.flatMap { PlaneFacts.planespotters($0, registration: f.registration) } }
        } else { isWhole = false }
        // Nobody can say that a plane isn't known while one of them hasn't answered.
        return (!f.isEmpty ? .found(f) : isWhole ? .unknown : .failed, isWhole)
    }

    /// adsbdb answers about the plane and its call sign at once. A plane it doesn't know may still fly a known route.
    private nonisolated static func adsbdb(hex: String, call: String?) async -> (Data?, Int)? {
        let both = await get("https://api.adsbdb.com/v0/aircraft/\(hex)" + (call.map { "?callsign=\($0)" } ?? ""))
        guard let call, both?.1 == 404 else { return both }
        return await get("https://api.adsbdb.com/v0/callsign/\(call)")
    }

    /// The answer and its status, or nil when there was none, as from a service that is overloaded or turns us away.
    private nonisolated static func get(_ address: String) async -> (Data?, Int)? {
        guard let url = URL(string: address), let (data, answer) = try? await session.data(from: url), let h = answer as? HTTPURLResponse, PlaneFacts.isAnswer(h.statusCode) else { return nil }
        return (data.count < 1_000_000 ? data : nil, h.statusCode)
    }
}

/// A picture shown from where it is, without keeping it. It keeps its size: where room is short, what holds it scrolls.
struct RemotePicture: View {
    let url: URL
    @State private var image: NSImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image, image.size.width > 0, image.size.height > 0 {
                Image(nsImage: image).resizable().aspectRatio(image.size.width / image.size.height, contentMode: .fit)
            } else if failed {
                Text("The photo didn’t load.").font(.caption).foregroundStyle(.secondary)
            } else {
                Rectangle().fill(.quaternary).aspectRatio(1.5, contentMode: .fit).overlay { ProgressView().controlSize(.small) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task(id: url) {
            image = nil; failed = false
            if let (data, answer) = try? await PlaneLookup.session.data(from: url), (answer as? HTTPURLResponse)?.statusCode ?? 200 == 200, let i = NSImage(data: data) { image = i } else { failed = true }
        }
    }
}

/// What the services know about a plane, under what the receiver heard, with who said it.
struct PlaneFactsView: View {
    @Environment(AppModel.self) private var model
    let craft: Craft

    var body: some View {
        if !model.looksUpPlanes {
            VStack(alignment: .leading, spacing: 4) {
                Text("Its type, owner, route and a photo can be looked up online.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Look Up Planes") { model.looksUpPlanes = true }.controlSize(.small)
                    .help("Asks adsbdb.com, adsb.lol and Planespotters.net about each plane you open. Settings can turn it off again.")
            }
            .padding(.top, 4)
        } else {
            Group {
                switch model.planeLookup.state(of: craft) {
                case .found(let f)?: found(f)
                case .unknown?: Text("adsbdb.com, adsb.lol and Planespotters.net don’t know this plane.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .failed?: Text("The services for planes didn’t answer. The app tries again in a few minutes.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .looking?, nil: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Looking it up…").foregroundStyle(.secondary) }
                }
            }
            .padding(.top, 4)
            .task(id: PlaneLookup.key(craft)) { model.planeLookup.lookUp(craft) }
        }
    }

    private func found(_ f: PlaneFacts) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let p = f.photo {
                Link(destination: p.page) { RemotePicture(url: p.picture).clipShape(.rect(cornerRadius: 4)) }
                    .buttonStyle(.plain).help("Opens the photo on Planespotters.net")
                Text(linked([("Photo © \(p.photographer), ", nil), ("Planespotters.net", p.page)])).font(.caption).foregroundStyle(.secondary)
            }
            if let t = f.type ?? f.registration { Text(f.type != nil && f.registration != nil ? "\(t), registered as \(f.registration!)" : t) }
            if let o = f.owner { Text("Belongs to \(o)") }
            if let r = f.route {
                Text(r.line).fixedSize(horizontal: false, vertical: true)
                    .help("\(r.airports). The route goes with the call sign. Airlines use some call signs for more than one flight, so now and then it is out of date.")
            }
            Text(credit(f.sources)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Who said what, in one line.
    private func credit(_ sources: [PlaneFacts.Source]) -> AttributedString {
        var parts: [(String, URL?)] = []
        func add(_ p: [(String, String?)]) { parts += p.map { ($0.0, $0.1.flatMap(URL.init(string:))) } }
        if sources.contains(.adsbdb) || sources.contains(.routes) {
            add([("From ", nil), ("adsbdb.com", "https://www.adsbdb.com")])
            if sources.contains(.adsbdb) { add([(", with data from ", nil), ("PlaneBase", "http://planebase.biz")]) }
            if sources.contains(.routes) { add([(sources.contains(.adsbdb) ? " and routes by David Taylor and Jim Mason" : ", with routes by David Taylor and Jim Mason", nil)]) }
        }
        if sources.contains(.adsbLol) {
            add([(parts.isEmpty ? "From " : ". Also from ", nil), ("adsb.lol", "https://adsb.lol"), (", under the ", nil), ("ODbL", "https://opendatacommons.org/licenses/odbl/1-0/")])
        }
        return parts.isEmpty ? AttributedString() : linked(parts + [(".", nil)])
    }

    private func linked(_ parts: [(String, URL?)]) -> AttributedString {
        parts.reduce(into: AttributedString()) { all, p in var a = AttributedString(p.0); a.link = p.1; all += a }
    }
}
