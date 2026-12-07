import Foundation
import HabitCore

/// Compound ("big") tasks are ordinary `TaskRecord`s; their small tasks point at them with `parentID`.
/// The big task is never ticked by itself: it is done on a day when all of its small tasks for that day are
/// done (`CompoundRules` in HabitCore). These helpers keep every screen reading that the same way.
extension Array where Element == TaskRecord {
    /// Specs for the rules. A small task follows its big task's kind and schedule; its own start and end
    /// days only narrow it (a small task added today does not change past days).
    var specs: [TaskSpec] {
        let byID = Dictionary(map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return map { task -> TaskSpec in
            let own = task.spec
            guard let parentID = task.parentID, let parent = byID[parentID] else { return own }
            let schedule = parent.spec
            let stops = [schedule.endDay, own.endDay].compactMap { $0 }
            return TaskSpec(
                id: task.id, kind: schedule.kind, repetition: schedule.repetition,
                startDay: Swift.max(schedule.startDay, own.startDay), endDay: stops.min(), parentID: parentID
            )
        }
    }

    /// Tasks that are shown on their own in lists (small tasks show under their big task).
    var topLevel: [TaskRecord] { filter { $0.parentID == nil } }

    /// Every small task of `parent`, in list order (including stopped ones).
    func parts(of parent: TaskRecord) -> [TaskRecord] {
        filter { $0.parentID == parent.id }
            .sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }
}

extension TaskRecord {
    /// A task "has history" when it or any of its small tasks was ever done; such a task is never removed,
    /// only stopped, so past days keep what they gave.
    func hasHistory(tasks: [TaskRecord], completions: [CompletionRecord]) -> Bool {
        let ids = Set([id] + tasks.filter { $0.parentID == id }.map(\.id))
        return completions.contains { ids.contains($0.taskID) }
    }
}

/// Which tasks count as done, with big tasks worked out from their small tasks.
struct DoneIndex {
    let tasks: [TaskRecord]
    let specs: [TaskSpec]
    let byDay: [DayKey: Set<UUID>]
    let calendar: Calendar

    init(tasks: [TaskRecord], completions: [CompletionRecord], calendar: Calendar = .app) {
        self.tasks = tasks
        self.specs = tasks.specs
        self.calendar = calendar
        var map: [DayKey: Set<UUID>] = [:]
        for completion in completions { map[completion.day, default: []].insert(completion.taskID) }
        self.byDay = map
    }

    /// Tasks done on `day`: the stored completions plus the big tasks they finish.
    func done(on day: DayKey) -> Set<UUID> {
        CompoundRules.withDoneParents(byDay[day] ?? [], on: day, specs: specs, completedByDay: byDay, calendar: calendar)
    }

    /// Every task done on any day ("anytime" tasks disappear once done).
    var everDone: Set<UUID> {
        byDay.keys.reduce(into: Set<UUID>()) { $0.formUnion(self.done(on: $1)) }
    }

    /// The small tasks of `parent` that apply on `day`, in list order. Empty for an ordinary task.
    func parts(of parent: TaskRecord, on day: DayKey) -> [TaskRecord] {
        let ids = Set(
            CompoundRules.parts(of: parent.id, on: day, specs: specs, completedByDay: byDay, calendar: calendar).map(\.id)
        )
        guard !ids.isEmpty else { return [] }
        return tasks.parts(of: parent).filter { ids.contains($0.id) }
    }

    /// One flag per piece of the day's main progress, in the order the tasks are shown: a big task gives
    /// one flag per small task, an ordinary task one flag.
    func segments(for shown: [TaskRecord], on day: DayKey) -> [Bool] {
        let doneSet = self.done(on: day)
        return shown.flatMap { task -> [Bool] in
            let taskParts = self.parts(of: task, on: day)
            return taskParts.isEmpty ? [doneSet.contains(task.id)] : taskParts.map { doneSet.contains($0.id) }
        }
    }
}
