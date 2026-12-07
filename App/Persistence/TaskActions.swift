import Foundation
import HabitCore
import SwiftData
import SwiftUI

/// What happened because of a completion, so the UI can celebrate.
struct CompletionOutcome {
    /// A task was marked done (false when a completion was removed).
    var didComplete = false
    var completedDay = false
    var newLevel: ProgressSummary?
    var newAchievements: [AchievementDef] = []
}

/// Everything needed to bring a hard-deleted task back.
struct DeletedTaskSnapshot {
    let id: UUID
    let title: String
    let kindRaw: String
    let repetitionData: Data?
    let startDayISO: String
    let endDayISO: String?
    let notes: String
    let createdAt: Date
    let sortOrder: Int
    var parentID: UUID? = nil
}

/// How to reverse a delete.
enum DeleteUndo {
    /// The task had history, so it was only stopped from today on.
    case restoreEndDay(TaskRecord, previous: String?)
    /// The task had no history and was removed completely.
    case recreate(DeletedTaskSnapshot)
    /// A big task together with its small tasks.
    indirect case compound(DeleteUndo, parts: [DeleteUndo])
}

@MainActor
enum TaskActions {
    /// Marks a task done for `day`, or removes that completion (which revokes its XP and points).
    /// A big task is never stored as done: ticking it ticks all of its small tasks for that day, and
    /// un-ticking it (when they are all done) un-ticks them.
    @discardableResult
    static func toggle(
        _ task: TaskRecord,
        on day: DayKey,
        tasks: [TaskRecord],
        completions: [CompletionRecord],
        context: ModelContext,
        now: Date,
        dayStartHour: Int
    ) -> CompletionOutcome {
        let index = DoneIndex(tasks: tasks, completions: completions)
        let parts = index.parts(of: task, on: day)
        let targets = parts.isEmpty ? [task] : parts
        let targetIDs = Set(targets.map(\.id))

        // An "anytime" task (or small task) done on an earlier day: un-ticking it removes that completion.
        if parts.isEmpty, task.repetition == nil, !(index.byDay[day] ?? []).contains(task.id),
           completions.contains(where: { $0.taskID == task.id }) {
            for completion in completions where completion.taskID == task.id { context.delete(completion) }
            try? context.save()
            return CompletionOutcome()
        }

        if index.done(on: day).contains(task.id) {
            // Undo: only that day's completions go (an "anytime" big task keeps small tasks done on other days).
            for completion in completions where targetIDs.contains(completion.taskID) && completion.day == day {
                context.delete(completion)
            }
            try? context.save()
            return CompletionOutcome()
        }

        let doneThatDay = index.byDay[day] ?? []
        let missing: [TaskRecord]
        if parts.isEmpty {
            missing = [task]
        } else if task.repetition == nil {
            // An "anytime" big task: small tasks already done on an earlier day stay done.
            let doneBefore = index.byDay.values.reduce(into: Set<UUID>()) { $0.formUnion($1) }
            missing = parts.filter { !doneBefore.contains($0.id) }
        } else {
            missing = parts.filter { !doneThatDay.contains($0.id) }
        }
        guard !missing.isEmpty else { return CompletionOutcome() }

        let before = ProgressSnapshot.make(
            tasks: tasks, completions: completions, now: now, dayStartHour: dayStartHour,
            extras: ProgressExtras.load(context: context)
        )
        let records = missing.map { CompletionRecord(taskID: $0.id, day: day, completedAt: now) }
        for record in records { context.insert(record) }
        try? context.save()
        let updated = completions + records
        let sync = AchievementActions.sync(tasks: tasks, completions: updated, context: context, now: now, dayStartHour: dayStartHour)
        let after = ProgressSnapshot.make(
            tasks: tasks, completions: updated, now: now, dayStartHour: dayStartHour,
            extras: ProgressExtras.load(context: context)
        )

        var outcome = CompletionOutcome()
        outcome.didComplete = true
        let isMain = tasks.specs.first(where: { $0.id == task.id })?.kind == .main
        if isMain, before.todayMain.state != .complete, after.todayMain.state == .complete {
            outcome.completedDay = true
        }
        if after.summary.level > before.summary.level {
            outcome.newLevel = after.summary
        }
        outcome.newAchievements = sync.unlocked
        return outcome
    }

    /// Deleting a task that has history only stops it from appearing from today on,
    /// so past days (and the streak) are not rewritten. Returns a token to undo it.
    static func delete(
        _ task: TaskRecord,
        completions: [CompletionRecord],
        context: ModelContext,
        today: DayKey
    ) -> DeleteUndo {
        let all = (try? context.fetch(FetchDescriptor<TaskRecord>())) ?? []
        let parts = all.parts(of: task).filter { $0.endDay == nil }
        let undo = deleteOne(task, hasHistory: task.hasHistory(tasks: all, completions: completions), context: context, today: today)
        guard !parts.isEmpty else {
            try? context.save()
            return undo
        }
        let partUndos = parts.map { part in
            deleteOne(part, hasHistory: completions.contains { $0.taskID == part.id }, context: context, today: today)
        }
        try? context.save()
        return .compound(undo, parts: partUndos)
    }

    /// Stops (history) or removes (no history) one task, without saving.
    private static func deleteOne(_ task: TaskRecord, hasHistory: Bool, context: ModelContext, today: DayKey) -> DeleteUndo {
        if hasHistory {
            let undo = DeleteUndo.restoreEndDay(task, previous: task.endDayISO)
            task.endDay = today
            return undo
        }
        let undo = DeleteUndo.recreate(DeletedTaskSnapshot(
            id: task.id, title: task.title, kindRaw: task.kindRaw, repetitionData: task.repetitionData,
            startDayISO: task.startDayISO, endDayISO: task.endDayISO, notes: task.notes,
            createdAt: task.createdAt, sortOrder: task.sortOrder, parentID: task.parentID
        ))
        context.delete(task)
        return undo
    }

    static func undoDelete(_ undo: DeleteUndo, context: ModelContext) {
        restore(undo, context: context)
        try? context.save()
    }

    private static func restore(_ undo: DeleteUndo, context: ModelContext) {
        switch undo {
        case .restoreEndDay(let task, let previous):
            task.endDayISO = previous
        case .recreate(let snapshot):
            let task = TaskRecord(
                id: snapshot.id, title: snapshot.title, kind: .main, repetition: nil,
                startDay: DayKey(isoString: snapshot.startDayISO) ?? DayKey(year: 1970, month: 1, day: 1),
                notes: snapshot.notes, createdAt: snapshot.createdAt, sortOrder: snapshot.sortOrder
            )
            task.kindRaw = snapshot.kindRaw
            task.repetitionData = snapshot.repetitionData
            task.endDayISO = snapshot.endDayISO
            task.parentID = snapshot.parentID
            context.insert(task)
        case .compound(let parent, let parts):
            restore(parent, context: context)
            for part in parts { restore(part, context: context) }
        }
    }

    /// Reorders the tasks shown in a list. Other tasks keep their places, so the
    /// order stays sensible on days that show a different set of tasks.
    static func move(
        displayed: [TaskRecord],
        from source: IndexSet,
        to destination: Int,
        allTasks: [TaskRecord],
        context: ModelContext
    ) {
        // Give every task a distinct position first (old data all starts at 0).
        let ordered = allTasks.sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
        for (index, task) in ordered.enumerated() { task.sortOrder = index }

        var reordered = displayed
        reordered.move(fromOffsets: source, toOffset: destination)
        let slots = displayed.map(\.sortOrder).sorted()
        for (task, slot) in zip(reordered, slots) { task.sortOrder = slot }
        try? context.save()
    }
}
