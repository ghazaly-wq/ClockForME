import Foundation

/// Which category the Tasks page shows. A task whose category was deleted counts as having none.
public enum CategoryFilter: Hashable, Sendable {
    case all
    case uncategorized
    case only(UUID)

    public func matches(_ categoryID: UUID?, existing: Set<UUID>) -> Bool {
        let id = categoryID.flatMap { existing.contains($0) ? $0 : nil }
        switch self {
        case .all: return true
        case .uncategorized: return id == nil
        case .only(let wanted): return id == wanted
        }
    }

    /// The filter to use after the categories changed: one for a deleted category goes back to "all".
    public func valid(existing: Set<UUID>) -> CategoryFilter {
        if case .only(let id) = self, !existing.contains(id) { return .all }
        return self
    }
}
