import Foundation
import HabitCore

extension TaskRecord {
    var custom: SlotCustom {
        get { customData.flatMap { try? JSONDecoder().decode(SlotCustom.self, from: $0) } ?? SlotCustom() }
        set { customData = newValue.isDefault ? nil : try? JSONEncoder().encode(newValue.cleaned) }
    }

    /// Takes the times of the alarm it belongs to.
    func copyTimes(from rule: AlarmRule) {
        time = rule.time
        extraPrayers = rule.extraPrayers
        extraClockTimes = rule.time.isPrayerBased ? [] : rule.extraClockTimes
        slotCustomData = rule.splitIntoParts ? AlarmRecord.encoded(rule.slotCustom) : nil
        routineEnd = rule.endDay
    }

    /// The task's time as an alarm rule, so the same planner resolves it (several prayers included).
    var timeRule: AlarmRule? {
        guard let time else { return nil }
        return AlarmRule(title: "", repetition: .daily, time: time, extraPrayers: extraPrayers, extraClockTimes: extraClockTimes,
                         splitIntoParts: slotCustomData != nil, slotCustom: AlarmRecord.decoded(slotCustomData))
    }

    /// Every moment this task is due on `day`, sorted: one for a plain time, several when its alarm
    /// follows several prayers. Prayer-based times need a provider; without one the result is empty.
    func dueDates(on day: DayKey, provider: PrayerTimeProviding?, calendar: Calendar) -> [Date] {
        guard let rule = timeRule else { return [] }
        return NotificationPlanner.dueTimes(of: rule, on: day, provider: provider, calendar: calendar)
    }

    /// The moment this task is due on `day` (tasks made from an alarm carry its time), if it has one.
    /// With several times this is the earliest. Prayer-based times need a provider; without one the result is nil.
    func dueDate(on day: DayKey, provider: PrayerTimeProviding?, calendar: Calendar) -> Date? {
        dueDates(on: day, provider: provider, calendar: calendar).first
    }

    /// What the next-task logic needs for this task today.
    func todayItem(done: Bool, on day: DayKey, provider: PrayerTimeProviding?, calendar: Calendar) -> TodayTaskItem {
        let dates = dueDates(on: day, provider: provider, calendar: calendar)
        return TodayTaskItem(id: id, isDone: done, time: dates.first, times: dates)
    }
}

/// The time wording a task row shows (the same on the Tasks page and on Home).
enum TaskTimeText {
    /// A plain time: its clock time. A prayer time: today's resolved time(s), or the wording ("بعد العصر بـ ١٠ دقائق")
    /// when no location is saved. With several prayers: every time (`showAll`), else the one the next-task rule
    /// would use (`followsNextRing` picks the next ring instead of the first).
    static func text(
        for task: TaskRecord,
        on day: DayKey,
        provider: PrayerTimeProviding?,
        calendar: Calendar,
        now: Date,
        showAll: Bool,
        followsNextRing: Bool,
        digits: DigitStyle
    ) -> String? {
        guard let time = task.time, let rule = task.timeRule else { return nil }
        // One clock time: just that time. Several clock times are shown like several prayers.
        if !time.isPrayerBased && rule.slots.count <= 1 { return AlarmText.summary(of: time, digits: digits) }

        let dates = task.dueDates(on: day, provider: provider, calendar: calendar)
        guard let first = dates.first else { return AlarmText.summary(of: rule, digits: digits) }
        guard dates.count > 1 else { return AlarmText.time(first, digits: digits) }

        if showAll {
            return dates.map { AlarmText.time($0, digits: digits) }.joined(separator: " · ")
        }
        let item = TodayTaskItem(id: task.id, isDone: false, time: first, times: dates)
        return AlarmText.time(item.effectiveTime(now: now, followsNextRing: followsNextRing) ?? first, digits: digits)
    }
}

extension Array where Element == TaskRecord {
    /// Earliest due time first; tasks without a time keep their current order at the end.
    func sortedByDueTime(on day: DayKey, provider: PrayerTimeProviding?, calendar: Calendar) -> [TaskRecord] {
        var keyed: [(index: Int, task: TaskRecord, due: Date)] = []
        for (index, task) in self.enumerated() {
            let due: Date = task.dueDate(on: day, provider: provider, calendar: calendar) ?? Date.distantFuture
            keyed.append((index: index, task: task, due: due))
        }
        keyed.sort { (a, b) -> Bool in
            if a.due == b.due { return a.index < b.index }
            return a.due < b.due
        }
        return keyed.map { $0.task }
    }
}
