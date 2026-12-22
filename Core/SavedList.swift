import Foundation

/// Reads lists that were saved as JSON. An entry that can't be read, because it's damaged or a newer version of the app
/// wrote it, costs only itself. The file as it was then stays beside the new one, since the next save writes over it.
enum SavedList {
    private struct Entry<T: Decodable>: Decodable {
        let value: T?
        init(from d: Swift.Decoder) { value = try? T(from: d) }
    }

    /// `isWhole` is false if something in the file couldn't be read. Without a file the list is empty, and whole.
    static func read<T: Decodable>(_ file: URL, of type: T.Type = T.self) -> (all: [T], isWhole: Bool) {
        guard FileManager.default.fileExists(atPath: file.path) else { return ([], true) }
        let data = (try? Data(contentsOf: file)) ?? Data(), decoder = JSONDecoder()
        // The list of bookmarks is inside something else.
        let all = (try? decoder.decode([Entry<T>].self, from: data)) ?? (try? decoder.decode([String: [Entry<T>]].self, from: data))?["all"]
        let good = all?.compactMap(\.value) ?? []
        if good.count == all?.count { return (good, true) }
        let aside = file.appendingPathExtension("damaged")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.copyItem(at: file, to: aside)
        return (good, false)
    }
}
