import Foundation
import Observation

/// The MeshCore radio on USB, what it says and the stations it heard. It has nothing to do with the receiver and works beside it.
@MainActor @Observable
final class MeshRadio {
    enum State: Equatable { case none, away, connecting, silent, listening, failed(String) }
    private(set) var state = State.none
    /// The one somebody picked. It's listened to whenever it's plugged in.
    private(set) var device: SerialDevice?
    private(set) var radio: MeshCore.Radio?
    /// The one heard last comes first.
    private(set) var stations: [MeshCore.Station] = []
    /// Since the app began to listen, whatever was in them.
    private(set) var packets: (count: Int, last: Date?) = (0, nil)

    @ObservationIgnored var received: (Message, _ waited: Bool) -> Void = { _, _ in }
    @ObservationIgnored private var link: MeshLink?
    /// Whatever an earlier connection still says doesn't count any more.
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var tried = Date.distantPast
    @ObservationIgnored private var isDemo = false
    @ObservationIgnored private var folder: URL?
    /// Whether something waits to be saved.
    @ObservationIgnored private var isDue = false
    private static let key = "meshRadio", days = 90.0
    private var saved: URL? { folder?.appending(path: "meshcore.json") }

    /// Begins anew in the demo or in the real app, if it isn't there already.
    func begin(demo: Bool, folder new: URL) {
        guard folder == nil || demo != isDemo else { return }
        save(); close()
        isDemo = demo; folder = new
        stations = demo ? [] : (saved.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([MeshCore.Station].self, from: $0) } ?? []).filter { ($0.heard ?? .distantPast).timeIntervalSinceNow > -Self.days * 86_400 }
        device = demo ? nil : UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(SerialDevice.self, from: $0) }
        if demo { open { q, received, _ in DemoMesh(queue: q, received: received) } } else { state = device == nil ? .none : .away; look() }
    }

    func choose(_ d: SerialDevice) {
        close()
        device = d
        UserDefaults.standard.set(try? JSONEncoder().encode(d), forKey: Self.key)
        state = .away; tried = .distantPast
        look()
    }
    /// What was heard stays.
    func disconnect() {
        close()
        device = nil; state = .none
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    /// Every two seconds: connects when the radio is there. Another program may be using it, so after a failure it waits a little.
    func look() {
        guard !isDemo, link == nil, let device else { return }
        let all = SerialDevice.connected
        guard let there = all.first(where: { $0.isSame(device) && $0.path == device.path }) ?? all.first(where: device.isSame) else { state = .away; return }
        if case .failed = state, Date().timeIntervalSince(tried) < 10 { return }
        tried = Date()
        open { q, received, ended in try SerialLink(path: there.path, queue: q, received: received, ended: ended) }
    }

    private func open(_ wire: @escaping MeshLink.Open) {
        session += 1
        let id = session
        func main(_ work: @escaping @MainActor () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated { if id == self.session { work() } } } }
        radio = nil; packets = (0, nil)
        // One that can't be opened stays “failed” while it's tried again, so that the reason can be read.
        if case .failed = state {} else { state = .connecting }
        link = MeshLink(wire, tell: { e in main { self.read(e) } }, ended: { why in main { self.close(); self.state = why.map(State.failed) ?? .away } })
    }
    private func close() { session += 1; link?.close(); link = nil; radio = nil }

    private func read(_ e: MeshCore.Session.Event) {
        switch e {
        case .radio(let r): radio = r; if state != .listening { state = .connecting }
        case .silent: state = .silent
        case .listening: state = .listening
        case .known(let s), .heard(let s): learn(s)
        case .message(let m, let waited): received(m, waited)
        case .packet: packets = (packets.count + 1, Date())
        }
    }
    /// Heard by a decoder of somebody's own, without a MeshCore radio.
    func heard(_ s: MeshCore.Station) { if !isDemo { learn(s) } }
    private func learn(_ s: MeshCore.Station) {
        var new = s
        if let i = stations.firstIndex(where: { $0.id == s.id }) { new = stations.remove(at: i); new.learn(s) }
        stations.insert(new, at: stations.firstIndex { ($0.heard ?? .distantPast) <= (new.heard ?? .distantPast) } ?? stations.endIndex)
        guard !isDue else { return }
        isDue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in MainActor.assumeIsolated { self?.save() } }
    }
    /// The radio keeps those it knows itself. Here those stay that were heard.
    func save() {
        guard isDue else { return }
        isDue = false
        guard !isDemo, let saved else { return }
        try? FileManager.default.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(stations.filter { $0.heard != nil }).write(to: saved, options: .atomic)
    }
}
