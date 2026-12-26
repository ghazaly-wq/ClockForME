import Foundation
import Observation
import SwiftData

/// How many page sessions are finished (for achievements). The main tabs stay alive, so watching every session with
/// `@Query` made them recompute all progress each time something was typed in a page.
@MainActor
@Observable
final class SessionCounter {
    static let shared = SessionCounter()

    private(set) var finished = 0

    private init() { refresh(context: AppEnvironment.shared.container.mainContext) }

    func refresh(context: ModelContext) {
        let count = Self.count(context: context)
        if count != finished { finished = count }
    }

    static func count(context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<PageSessionRecord>(predicate: #Predicate { $0.isFinished })
        return (try? context.fetchCount(descriptor)) ?? 0
    }
}
