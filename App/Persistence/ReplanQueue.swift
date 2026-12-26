import Foundation

/// Runs one alarm re-plan at a time. A request made while one is running waits for a run that starts after it
/// (so it sees its data); more requests meanwhile share that same waiting run.
@MainActor
final class ReplanQueue {
    static let shared = ReplanQueue()

    private var running: Task<Void, Never>?
    private var waiting: Task<Void, Never>?

    func run(_ work: @escaping @MainActor () async -> Void) async {
        if let waiting {
            await waiting.value
            return
        }
        let previous = running
        let task = Task { @MainActor in
            await previous?.value
            self.running = self.waiting
            self.waiting = nil
            await work()
        }
        waiting = task
        await task.value
    }
}
