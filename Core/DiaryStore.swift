import Foundation

/// Reads and writes share a queue. A failed write stays available to a receiver
/// restart, and the next save retries it even if no new entries have arrived.
final class DiaryStore {
    private let file: URL
    private let queue = DispatchQueue(label: "diary", qos: .utility)
    private var savedVersion = 0
    private var pending: Diary?
    private let onError: (String) -> Void

    init(file: URL, onError: @escaping (String) -> Void = { NSLog("%@", $0) }) {
        self.file = file
        self.onError = onError
    }

    func load() -> Diary {
        queue.sync {
            if let pending { return pending }
            let entries = try? JSONDecoder().decode([Diary.Entry].self, from: Data(contentsOf: file))
            savedVersion = 0
            return Diary(entries ?? [])
        }
    }

    func save(_ diary: Diary) {
        queue.async { [self] in
            guard diary.version != savedVersion else { return }
            pending = diary
            writePending()
        }
    }

    func flush() { queue.sync { writePending() } }

    private func writePending() {
        guard let diary = pending else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(diary.kept).write(to: file, options: .atomic)
            savedVersion = diary.version
            pending = nil
        } catch {
            onError("Could not save the diary. \(error.localizedDescription)")
        }
    }
}
