import Foundation

/// Keeps what was read from digital modes: a file for each day (UTC), with a line of JSON for each message.
final class MessageStore {
    private let folder: URL
    private let queue = DispatchQueue(label: "messages", qos: .utility)
    /// Files are deleted when their last message is this many days old.
    private var retention: Int
    var days: Int {
        get { queue.sync { retention } }
        set { queue.sync { retention = newValue } }
    }

    init(folder: URL, days: Int = 1) {
        retention = days
        self.folder = folder.appending(path: "Messages")
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
    }

    private static let day = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = .sortedKeys; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
    private func file(_ t: Date) -> URL { folder.appending(path: "\(t.formatted(Self.day)).jsonl") }
    /// Oldest first.
    private var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Takes messages newest first, the way they are shown.
    func add(_ new: [Message]) {
        guard !new.isEmpty else { return }
        queue.async { [self] in
            for (url, some) in Dictionary(grouping: new.reversed(), by: { file($0.time) }) {
                let lines = some.compactMap { try? Self.encoder.encode($0) }.reduce(into: Data()) { $0 += $1 + [10] }
                do {
                    if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
                    let f = try FileHandle(forWritingTo: url)
                    defer { try? f.close() }
                    try f.seekToEnd()
                    try f.write(contentsOf: lines)
                } catch { NSLog("Could not save messages: \(error.localizedDescription)") }
            }
        }
    }

    /// The latest messages, newest first.
    func newest(_ most: Int) -> [Message] {
        queue.sync {
            var out: [Message] = []
            for f in files.reversed() where out.count < most {
                guard let data = try? Data(contentsOf: f, options: .alwaysMapped) else { continue }
                out += data.split(separator: 10).suffix(most - out.count).reversed().compactMap { try? Self.decoder.decode(Message.self, from: $0) }
            }
            return out
        }
    }

    func tidy(now: Date = Date()) {
        queue.async { [self] in
            let oldest = file(now.addingTimeInterval(-Double(retention) * 86_400)).lastPathComponent
            for f in files where f.lastPathComponent < oldest { try? FileManager.default.removeItem(at: f) }
        }
    }
}
