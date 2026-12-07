import Foundation

public enum TaskKind: String, Codable, CaseIterable, Sendable {
    /// The day's focus: drives the streak and the Live Activity.
    case main
    /// Extra tasks: same XP, but no effect on the streak.
    case secondary
}

/// The scheduling facts about a task that the rules need (no UI, no storage).
public struct TaskSpec: Equatable, Sendable {
    public let id: UUID
    public let kind: TaskKind
    /// `nil` means "anytime, until done" (secondary tasks only).
    public let repetition: Repetition?
    /// First day the task can appear.
    public let startDay: DayKey
    /// The day the task stopped appearing (exclusive). History before it is kept.
    public let endDay: DayKey?
    /// Set for a small task inside a compound ("big") task. The small task follows its parent's schedule.
    public let parentID: UUID?

    public init(
        id: UUID, kind: TaskKind, repetition: Repetition?, startDay: DayKey, endDay: DayKey? = nil,
        parentID: UUID? = nil
    ) {
        self.id = id
        self.kind = kind
        self.repetition = repetition
        self.startDay = startDay
        self.endDay = endDay
        self.parentID = parentID
    }

    public func isScheduled(on day: DayKey, calendar: Calendar) -> Bool {
        guard let repetition else { return false }
        if day < startDay { return false }
        if let endDay, day >= endDay { return false }
        return repetition.occurs(on: day, calendar: calendar)
    }
}

/// How much of a day's main tasks is done. A compound task counts by its small tasks
/// (each small task is one part of the day), not as one task of its own.
public struct DayProgress: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case noTasks    // nothing scheduled: neutral
        case none       // tasks scheduled, 0% done
        case partial    // some done, not all
        case complete   // all done
    }

    public let total: Int
    public let completed: Int

    public init(total: Int, completed: Int) {
        self.total = max(0, total)
        self.completed = min(max(0, completed), max(0, total))
    }

    public var state: State {
        if total == 0 { return .noTasks }
        if completed == 0 { return .none }
        return completed == total ? .complete : .partial
    }

    public var fraction: Double {
        total == 0 ? 0 : Double(completed) / Double(total)
    }

    /// The day is done enough to grow the streak (at least `StreakRules.streakPercent`).
    /// Integer math so 3 of 5 is exactly 60%.
    public var countsForStreak: Bool {
        total > 0 && completed * 100 >= total * StreakRules.streakPercent
    }

    /// Progress of the main tasks scheduled on `day`. A compound task with small tasks that day
    /// is replaced by its small tasks; a compound task without any counts as one ordinary task.
    public static func compute(day: DayKey, specs: [TaskSpec], completedIDs: Set<UUID>, calendar: Calendar) -> DayProgress {
        var total = 0
        var done = 0
        for unit in units(on: day, specs: specs, calendar: calendar) {
            total += 1
            if completedIDs.contains(unit) { done += 1 }
        }
        return DayProgress(total: total, completed: done)
    }

    /// The ids that make up the day's main progress: ordinary main tasks, and the small tasks
    /// of main compound tasks (in place of the compound task itself).
    public static func units(on day: DayKey, specs: [TaskSpec], calendar: Calendar) -> [UUID] {
        let byID = Dictionary(specs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var parentsWithParts = Set<UUID>()
        for spec in specs {
            guard let parentID = spec.parentID, let parent = byID[parentID],
                  spec.isScheduled(on: day, calendar: calendar),
                  parent.isScheduled(on: day, calendar: calendar) else { continue }
            parentsWithParts.insert(parentID)
        }

        var units: [UUID] = []
        for spec in specs where spec.isScheduled(on: day, calendar: calendar) {
            if let parentID = spec.parentID, let parent = byID[parentID] {
                if parent.kind == .main, parent.isScheduled(on: day, calendar: calendar) { units.append(spec.id) }
            } else if spec.kind == .main, !parentsWithParts.contains(spec.id) {
                // An orphaned small task (its parent is gone) counts like an ordinary task.
                units.append(spec.id)
            }
        }
        return units
    }
}

/// Compound ("big") tasks: a task made of small tasks. The big task is never ticked by itself:
/// it is done on a day when every one of its small tasks for that day is done. Nothing about it
/// is stored, so un-ticking a small task takes the big task's reward back automatically.
public enum CompoundRules {
    /// The small tasks of `parentID` that apply on `day` (for an "anytime" parent: every small task that
    /// is still active or was done at some point).
    public static func parts(
        of parentID: UUID, on day: DayKey, specs: [TaskSpec],
        completedByDay: [DayKey: Set<UUID>], calendar: Calendar
    ) -> [TaskSpec] {
        guard let parent = specs.first(where: { $0.id == parentID }) else { return [] }
        let children = specs.filter { $0.parentID == parentID }
        if parent.repetition == nil {
            let everDone = completedByDay.values.reduce(into: Set<UUID>()) { $0.formUnion($1) }
            return children.filter { $0.endDay == nil || everDone.contains($0.id) }
        }
        guard parent.isScheduled(on: day, calendar: calendar) else { return [] }
        return children.filter { $0.isScheduled(on: day, calendar: calendar) }
    }

    /// Compound tasks that count as done on `day`.
    /// - Scheduled parent: every small task scheduled that day is done that day.
    /// - "Anytime" parent: every small task is done (on any day), and the last of them was done on `day`.
    public static func doneParents(
        on day: DayKey, specs: [TaskSpec], completedByDay: [DayKey: Set<UUID>], calendar: Calendar
    ) -> Set<UUID> {
        let parentIDs = Set(specs.compactMap(\.parentID))
        let byID = Dictionary(specs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var done = Set<UUID>()
        for parentID in parentIDs {
            guard let parent = byID[parentID] else { continue }
            let parts = parts(of: parentID, on: day, specs: specs, completedByDay: completedByDay, calendar: calendar)
            guard !parts.isEmpty else { continue }
            if parent.repetition == nil {
                // The first day each small task was done; the big task is done on the latest of those days.
                var finishedOn: DayKey?
                var allDone = true
                for part in parts {
                    let days = completedByDay.compactMap { $0.value.contains(part.id) ? $0.key : nil }
                    guard let first = days.min() else { allDone = false; break }
                    finishedOn = finishedOn.map { max($0, first) } ?? first
                }
                if allDone, finishedOn == day { done.insert(parentID) }
            } else {
                let doneToday = completedByDay[day] ?? []
                if parts.allSatisfy({ doneToday.contains($0.id) }) { done.insert(parentID) }
            }
        }
        return done
    }

    /// `completedIDs` plus the compound tasks that those completions finish on `day`.
    public static func withDoneParents(
        _ completedIDs: Set<UUID>, on day: DayKey, specs: [TaskSpec],
        completedByDay: [DayKey: Set<UUID>], calendar: Calendar
    ) -> Set<UUID> {
        completedIDs.union(doneParents(on: day, specs: specs, completedByDay: completedByDay, calendar: calendar))
    }

    /// How many times a compound task was finished across the whole history up to `today`.
    public static func completedCount(
        specs: [TaskSpec], completedByDay: [DayKey: Set<UUID>], through today: DayKey, calendar: Calendar
    ) -> Int {
        guard specs.contains(where: { $0.parentID != nil }) else { return 0 }
        return completedByDay.keys
            .filter { $0 <= today }
            .reduce(0) { $0 + doneParents(on: $1, specs: specs, completedByDay: completedByDay, calendar: calendar).count }
    }
}
