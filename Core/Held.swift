import Foundation

/// The order of a list at the moment somebody clicked one of its lines. Whatever arrives later would push that line down and
/// out of sight, so it waits until it's asked for.
struct Held<ID: Hashable> {
    private let ids: [ID], known: Set<ID>
    init(_ ids: [ID]) { self.ids = ids; known = Set(ids) }

    func contains(_ id: ID) -> Bool { known.contains(id) }
    /// The same lines in the same order with their latest contents, without those that no longer exist in `all`.
    func arrange<T: Identifiable>(_ all: [T]) -> [T] where T.ID == ID {
        let there = Dictionary(all.lazy.filter { known.contains($0.id) }.map { ($0.id, $0) }) { a, _ in a }
        return ids.compactMap { there[$0] }
    }
    /// What isn't among them.
    func rest<T: Identifiable>(_ now: [T]) -> [T] where T.ID == ID { now.filter { !known.contains($0.id) } }
}
