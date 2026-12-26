import Foundation
import HabitCore
import SwiftData

/// What happened to an alarm that was deleted, so it can come back.
struct DeletedAlarmSnapshot {
    let rule: AlarmRule
    let createdAt: Date
    /// Deleting a main-task alarm also removes its task; these bring it back.
    let taskUndos: [DeleteUndo]
    let taskIDs: [UUID]
}

/// A task delete from the Tasks list, plus the alarm that went with it (if any).
struct TaskDeletion {
    let taskUndo: DeleteUndo
    let alarm: DeletedAlarmSnapshot?
}

@MainActor
enum AlarmActions {
    // MARK: - Linking alarms with main tasks

    /// Keeps the task linked to a main-task alarm in step with the alarm.
    /// Past days are never rewritten: if the schedule changes and the task has history,
    /// the old task stops today and a new one starts.
    static func syncLinkedTask(
        for alarm: AlarmRecord,
        categoryID: UUID?,
        tasks: [TaskRecord],
        completions: [CompletionRecord],
        context: ModelContext,
        today: DayKey
    ) {
        guard alarm.isMainTask else { return }
        let repetition = alarm.repetition
        var start = today
        if case .once(let day) = repetition { start = day }

        let linked = tasks.first { $0.alarmID == alarm.id && $0.endDay == nil && $0.parentID == nil }
        guard let linked else {
            let order = (tasks.map(\.sortOrder).max() ?? -1) + 1
            let task = TaskRecord(title: alarm.title, kind: .main, repetition: repetition, startDay: start, sortOrder: order)
            task.alarmID = alarm.id
            task.copyTimes(from: alarm.rule)
            task.categoryID = categoryID
            context.insert(task)
            syncSlotParts(of: task, rule: alarm.rule, tasks: tasks, completions: completions, context: context, today: today)
            try? context.save()
            return
        }

        let hasHistory = linked.hasHistory(tasks: tasks, completions: completions)
        let scheduleChanged = linked.kind != .main || linked.repetition != repetition
        if hasHistory && scheduleChanged {
            linked.endDay = today
            linked.alarmID = nil
            let task = TaskRecord(title: alarm.title, kind: .main, repetition: repetition, startDay: start, notes: linked.notes, sortOrder: linked.sortOrder)
            task.alarmID = alarm.id
            task.copyTimes(from: alarm.rule)
            task.categoryID = categoryID
            context.insert(task)
            // The old task keeps its past; its per-time small tasks stop with it, the new task gets fresh ones.
            syncSlotParts(of: linked, rule: nil, tasks: tasks, completions: completions, context: context, today: today)
            syncSlotParts(of: task, rule: alarm.rule, tasks: tasks, completions: completions, context: context, today: today)
        } else {
            linked.title = alarm.title
            linked.copyTimes(from: alarm.rule)
            linked.categoryID = categoryID
            linked.kind = .main
            linked.repetition = repetition
            if case .once(let day) = repetition {
                linked.startDay = day
            } else {
                linked.startDay = min(linked.startDay, today)
            }
            syncSlotParts(of: linked, rule: alarm.rule, tasks: tasks, completions: completions, context: context, today: today)
        }
        try? context.save()
    }

    // MARK: - One small task per alarm time

    /// Makes the linked task's per-time small tasks match the alarm: one per prayer or clock time when
    /// `rule.makesParts`, none otherwise (pass nil to remove them). Small tasks the owner typed are left alone.
    /// A removed time keeps its history (stopped from today); a new one starts today, so past days don't change.
    static func syncSlotParts(
        of task: TaskRecord,
        rule: AlarmRule?,
        tasks: [TaskRecord],
        completions: [CompletionRecord],
        context: ModelContext,
        today: DayKey
    ) {
        let wanted = (rule?.makesParts == true) ? (rule?.slots ?? []) : []
        let existing = tasks.parts(of: task).filter { $0.slotKey != nil && $0.endDay == nil }
        var start = today
        if case .once(let day)? = task.repetition { start = day }

        for (order, slot) in wanted.enumerated() {
            guard let rule else { break }
            let part: TaskRecord
            if let found = existing.first(where: { $0.slotKey == slot.key }) {
                part = found
            } else {
                part = TaskRecord(title: "", kind: task.kind, repetition: task.repetition, startDay: start)
                part.parentID = task.id
                part.slotKey = slot.key
                context.insert(part)
            }
            let custom = rule.custom(of: slot)?.cleaned
            part.title = custom?.title ?? slotTitle(slot, rule: rule)
            part.time = custom?.time ?? rule.time(of: slot)
            part.kind = task.kind
            part.repetition = task.repetition
            part.sortOrder = order
        }

        let wantedKeys = Set(wanted.map(\.key))
        for part in existing where !wantedKeys.contains(part.slotKey ?? "") {
            if completions.contains(where: { $0.taskID == part.id }) {
                part.endDay = today
            } else {
                context.delete(part)
            }
        }
        syncPartAlarms(context: context)
    }

    /// Gives every small task that has choices of its own its alarm, and removes the alarms no small task needs any
    /// more. Reads everything fresh and can run any number of times; every save, delete and undo ends here.
    static func syncPartAlarms(context: ModelContext) {
        guard let allTasks = try? context.fetch(FetchDescriptor<TaskRecord>()),
              let allAlarms = try? context.fetch(FetchDescriptor<AlarmRecord>()) else { return }
        let tasks = allTasks.filter { !$0.isDeleted }
        let alarms = allAlarms.filter { !$0.isDeleted }
        let own = Dictionary(
            alarms.compactMap { alarm in alarm.partTaskID.map { ($0, alarm) } }, uniquingKeysWith: { first, _ in first }
        )
        let main = alarms.filter { $0.partTaskID == nil }
        guard !own.isEmpty || main.contains(where: { $0.slotCustomData != nil }) || tasks.contains(where: { $0.customData != nil })
        else { return }

        let pages = (try? context.fetch(FetchDescriptor<PageRecord>())) ?? []
        var needed = Set<UUID>()
        var attached = Set<UUID>()
        for task in tasks where task.parentID == nil && task.endDay == nil {
            let base = main.first { $0.id == task.alarmID } ?? main.first { $0.linkedPageID != nil && $0.linkedPageID == task.pageID }
            if let base {
                attached.insert(base.id)
                // Comes back after an undo (see the end of this function).
                if let page = pages.first(where: { $0.id == base.linkedPageID && !$0.isTemplate }) {
                    base.splitIntoParts = page.definition.isMainTask && page.definition.schedule?.splitIntoParts == true
                }
            }
            let rule = base?.rule
            let slots = Dictionary((rule?.slots ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
            for part in tasks.parts(of: task) where part.endDay == nil {
                let slot = part.slotKey.flatMap { slots[$0] }
                let custom = part.slotKey == nil ? part.custom : slot.flatMap { rule?.custom(of: $0) } ?? SlotCustom()
                let existing = own[part.id]
                var enabled = rule?.isEnabled ?? existing?.isEnabled ?? true
                // A one-time alarm switches itself off after its last ring; a later small task must still ring.
                if case .once? = task.repetition, existing?.isEnabled == true { enabled = true }
                let wanted = task.repetition.flatMap { repetition in
                    custom.alarmRule(
                        id: existing?.id ?? UUID(), partID: part.id, title: task.title + ": " + part.title,
                        repetition: repetition, endDay: task.routineEnd, isEnabled: enabled, parent: rule,
                        slotTime: slot.flatMap { rule?.time(of: $0) }
                    )
                }
                if part.slotKey == nil, part.time != wanted?.time { part.time = wanted?.time }
                part.blocksApps = wanted != nil && custom.blocksApps
                part.alarmID = wanted?.id
                guard let wanted else { continue }
                needed.insert(part.id)
                if let existing { existing.apply(wanted) } else { context.insert(AlarmRecord(rule: wanted)) }
            }
        }
        for (partID, alarm) in own where !needed.contains(partID) {
            AlarmScheduler.cancelAll(forRule: alarm.id)
            context.delete(alarm)
        }
        // An alarm whose task is gone has no small tasks to leave a time to, so it rings at all of its times.
        for alarm in main where alarm.splitIntoParts && !attached.contains(alarm.id) { alarm.splitIntoParts = false }
        try? context.save()
    }

    /// Switches an alarm, with the alarms of its small tasks.
    static func setEnabled(_ enabled: Bool, alarm: AlarmRecord, alarms: [AlarmRecord], tasks: [TaskRecord], context: ModelContext) {
        let group = [alarm] + partAlarms(of: alarm, alarms: alarms, tasks: tasks)
        for item in group {
            item.isEnabled = enabled
            if !enabled { AlarmScheduler.cancelAll(forRule: item.id) }
        }
        try? context.save()
    }

    /// The alarms of the small tasks of the task (or page) `alarm` belongs to, earliest small task first.
    static func partAlarms(of alarm: AlarmRecord, alarms: [AlarmRecord], tasks: [TaskRecord]) -> [AlarmRecord] {
        guard alarm.partTaskID == nil else { return [] }
        let owners = tasks.filter {
            $0.parentID == nil && $0.endDay == nil
                && ($0.alarmID == alarm.id || (alarm.linkedPageID != nil && $0.pageID == alarm.linkedPageID))
        }
        return owners.flatMap { tasks.parts(of: $0) }.compactMap { part in alarms.first { $0.partTaskID == part.id } }
    }

    /// "الفجر" for a prayer time, "7:30 ص" for a clock time.
    static func slotTitle(_ slot: AlarmSlot, rule: AlarmRule) -> String {
        switch slot {
        case .prayer(let prayer):
            return AlarmText.name(of: prayer)
        case .clock(let clock):
            let digits = DigitStyle(storedValue: UserDefaults.standard.string(forKey: SettingsKey.digitStyle) ?? "")
            return AlarmText.summary(of: .clock(hour: clock.hour, minute: clock.minute), digits: digits)
        }
    }

    /// The alarm stops being a main-task alarm: keep the task as a normal one, or remove it
    /// (a task with history is only stopped from today, like any delete).
    static func unlinkTask(
        of alarm: AlarmRecord,
        deleteTask: Bool,
        tasks: [TaskRecord],
        completions: [CompletionRecord],
        context: ModelContext,
        today: DayKey
    ) {
        for task in tasks where task.alarmID == alarm.id {
            if !deleteTask {
                syncSlotParts(of: task, rule: nil, tasks: tasks, completions: completions, context: context, today: today)
            }
            if deleteTask && task.endDay == nil {
                let hadHistory = task.hasHistory(tasks: tasks, completions: completions)
                _ = TaskActions.delete(task, completions: completions, context: context, today: today)
                if !hadHistory { continue }   // removed completely
            }
            task.alarmID = nil
        }
        try? context.save()
    }

    static func hasLinkedTask(_ alarm: AlarmRecord, tasks: [TaskRecord]) -> Bool {
        tasks.contains { $0.alarmID == alarm.id && $0.endDay == nil }
    }

    // MARK: - Delete / undo

    /// Deleting an alarm also removes the main task linked to it (a task with history is only
    /// stopped from today, like any delete) and cancels anything AlarmKit still holds, even a snoozed alarm.
    static func delete(
        _ alarm: AlarmRecord,
        tasks: [TaskRecord],
        completions: [CompletionRecord],
        context: ModelContext,
        today: DayKey
    ) -> DeletedAlarmSnapshot {
        // Taken first: deleting the task below already changes the alarm.
        let rule = alarm.rule
        var undos: [DeleteUndo] = []
        var ids: [UUID] = []
        for task in tasks where task.alarmID == alarm.id && task.endDay == nil {
            ids.append(task.id)
            undos.append(TaskActions.delete(task, completions: completions, context: context, today: today))
        }
        let snapshot = DeletedAlarmSnapshot(rule: rule, createdAt: alarm.createdAt, taskUndos: undos, taskIDs: ids)
        AlarmScheduler.cancelAll(forRule: alarm.id)
        context.delete(alarm)
        try? context.save()
        return snapshot
    }

    static func undoDelete(_ snapshot: DeletedAlarmSnapshot, context: ModelContext) {
        context.insert(AlarmRecord(rule: snapshot.rule, createdAt: snapshot.createdAt))
        for undo in snapshot.taskUndos { TaskActions.undoDelete(undo, context: context) }
        let tasks = (try? context.fetch(FetchDescriptor<TaskRecord>())) ?? []
        for task in tasks where snapshot.taskIDs.contains(task.id) { task.alarmID = snapshot.rule.id }
        try? context.save()
        syncPartAlarms(context: context)
    }

    // MARK: - Deleting a task that came from an alarm

    /// Deleting a task from the Tasks list also deletes the alarm it was made from.
    static func deleteTask(
        _ task: TaskRecord,
        alarms: [AlarmRecord],
        completions: [CompletionRecord],
        context: ModelContext,
        today: DayKey
    ) -> TaskDeletion {
        var alarmSnapshot: DeletedAlarmSnapshot?
        if let alarmID = task.alarmID, let alarm = alarms.first(where: { $0.id == alarmID }) {
            alarmSnapshot = DeletedAlarmSnapshot(rule: alarm.rule, createdAt: alarm.createdAt, taskUndos: [], taskIDs: [task.id])
            AlarmScheduler.cancelAll(forRule: alarm.id)
            context.delete(alarm)
        }
        let undo = TaskActions.delete(task, completions: completions, context: context, today: today)
        try? context.save()
        return TaskDeletion(taskUndo: undo, alarm: alarmSnapshot)
    }

    static func undoDeleteTask(_ deletion: TaskDeletion, context: ModelContext) {
        if let alarm = deletion.alarm {
            context.insert(AlarmRecord(rule: alarm.rule, createdAt: alarm.createdAt))
        }
        TaskActions.undoDelete(deletion.taskUndo, context: context)
        if let alarm = deletion.alarm {
            let tasks = (try? context.fetch(FetchDescriptor<TaskRecord>())) ?? []
            for task in tasks where alarm.taskIDs.contains(task.id) { task.alarmID = alarm.rule.id }
        }
        try? context.save()
        syncPartAlarms(context: context)
    }

    // MARK: - From the notification button

    /// "تم ✓" on a notification: completes today's linked main task, in the background.
    static func completeLinkedTask(alarmID: UUID, container: ModelContainer) {
        let context = ModelContext(container)
        let calendar = Calendar.app
        let dayStartHour = UserDefaults.standard.integer(forKey: SettingsKey.dayStartHour)
        let today = DayKey(date: Date(), calendar: calendar, dayStartHour: dayStartHour)
        let tasks = (try? context.fetch(FetchDescriptor<TaskRecord>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<CompletionRecord>())) ?? []
        let index = DoneIndex(tasks: tasks, completions: completions, calendar: calendar)
        let doneToday = index.byDay[today] ?? []
        for task in tasks where task.alarmID == alarmID && (task.kind == .main || task.parentID != nil) && task.spec.isScheduled(on: today, calendar: calendar) {
            // A big task is finished by finishing its small tasks.
            let parts = index.parts(of: task, on: today)
            for target in (parts.isEmpty ? [task] : parts) where !doneToday.contains(target.id) {
                context.insert(CompletionRecord(taskID: target.id, day: today))
            }
        }
        try? context.save()
    }

    /// Tasks made from an alarm before tasks had a time get it now, and tasks made before alarms could
    /// follow several prayers pick up the extra prayers of their alarm (or of their page's alarm).
    static func backfillTaskTimes(context: ModelContext) {
        let alarms = (try? context.fetch(FetchDescriptor<AlarmRecord>())) ?? []
        let tasks = (try? context.fetch(FetchDescriptor<TaskRecord>())) ?? []
        var changed = false
        for task in tasks where task.endDay == nil {
            let alarm: AlarmRecord?
            if let alarmID = task.alarmID {
                alarm = alarms.first { $0.id == alarmID }
            } else if let pageID = task.pageID {
                alarm = alarms.first { $0.linkedPageID == pageID && $0.partTaskID == nil }
            } else {
                alarm = nil
            }
            guard let alarm else { continue }
            if task.timeData == nil {
                task.time = alarm.time
                changed = true
            }
            if task.extraPrayers != alarm.extraPrayers && task.time == alarm.time {
                task.extraPrayers = alarm.extraPrayers
                changed = true
            }
            if task.extraClockTimes != alarm.extraClockTimes && task.time == alarm.time {
                task.extraClockTimes = alarm.extraClockTimes
                changed = true
            }
            let choices = alarm.splitIntoParts ? alarm.slotCustomData : nil
            if task.parentID == nil, task.slotCustomData != choices, task.time == alarm.time {
                task.slotCustomData = choices
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    // MARK: - Finished one-time alarms

    /// A one-time alarm switches itself off after it has rung (it stays in the list, like the Clock app).
    static func expireFinished(context: ModelContext, now: Date = Date()) {
        let calendar = Calendar.app
        let alarms = (try? context.fetch(FetchDescriptor<AlarmRecord>())) ?? []
        let provider = PrayerLocation.load()?.provider
        var changed = false
        for alarm in alarms where alarm.isEnabled {
            guard case .once(let day) = alarm.repetition,
                  // After its last ring of the day: an alarm can have several times.
                  let last = NotificationPlanner.fireDates(of: alarm.rule, on: day, provider: provider, calendar: calendar).last
                    ?? day.adding(days: 1, calendar: calendar)?.startDate(calendar: calendar, dayStartHour: 0),
                  last <= now else { continue }
            alarm.isEnabled = false
            changed = true
        }
        if changed { try? context.save() }
    }

    // MARK: - Re-planning

    /// After any alarm is saved or switched on: ask for notification permission the first
    /// time (never earlier), then refresh the pending notifications.
    static func requestAndReplan() async {
        let container = AppEnvironment.shared.container
        let context = ModelContext(container)
        let rules = ((try? context.fetch(FetchDescriptor<AlarmRecord>())) ?? []).map(\.rule).filter(\.isEnabled)
        if rules.contains(where: { $0.delivery == .alarm }) { await AlarmScheduler.requestAuthorizationIfNeeded() }
        if rules.contains(where: { $0.delivery == .notification }) { await AlarmNotifier.requestAuthorizationIfNeeded() }
        await replan(container: container)
    }

    /// Alarm/day pairs whose linked task (a main-task alarm's task, or a page's task) is already done, as
    /// `NotificationPlanner.doneKey`s: those days' rings are not scheduled, so finishing a task early silences its alarm.
    static func completedOccurrences(
        alarms: [AlarmRecord], tasks: [TaskRecord], completions: [CompletionRecord]
    ) -> Set<String> {
        var alarmsOfTask: [UUID: [UUID]] = [:]
        for task in tasks where task.kind == .main || task.parentID != nil {
            var ids: [UUID] = []
            if let alarmID = task.alarmID { ids.append(alarmID) }
            if let pageID = task.pageID { ids += alarms.filter { $0.linkedPageID == pageID && $0.partTaskID == nil }.map(\.id) }
            if !ids.isEmpty { alarmsOfTask[task.id] = ids }
        }
        // A big task counts as done on a day when all its small tasks are.
        let index = DoneIndex(tasks: tasks, completions: completions)
        // A per-time small task silences only its own ring: (its alarm, its slot) by small-task id.
        var slotOfPart: [UUID: (alarmIDs: [UUID], key: String)] = [:]
        for part in tasks {
            guard let key = part.slotKey, let parentID = part.parentID, let alarmIDs = alarmsOfTask[parentID] else { continue }
            slotOfPart[part.id] = (alarmIDs, key)
        }
        var keys = Set<String>()
        for day in index.byDay.keys {
            for taskID in index.done(on: day) {
                for alarmID in alarmsOfTask[taskID] ?? [] {
                    keys.insert(NotificationPlanner.doneKey(alarmID: alarmID, day: day))
                }
                if let slot = slotOfPart[taskID] {
                    for alarmID in slot.alarmIDs {
                        keys.insert(NotificationPlanner.doneKey(alarmID: alarmID, day: day, slotKey: slot.key))
                    }
                }
            }
        }
        return keys
    }

    /// Reads alarms and the prayer location from storage and refreshes the pending notifications.
    /// Runs never overlap: an older run could otherwise schedule an alarm that a newer one had just cancelled.
    static func replan(container: ModelContainer) async {
        await ReplanQueue.shared.run { await performReplan(container: container) }
    }

    private static func performReplan(container: ModelContainer) async {
        let context = ModelContext(container)
        expireFinished(context: context)
        backfillTaskTimes(context: context)
        let records = (try? context.fetch(FetchDescriptor<AlarmRecord>())) ?? []
        let alarms = records.map(\.rule)
        let tasks = (try? context.fetch(FetchDescriptor<TaskRecord>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<CompletionRecord>())) ?? []
        let completed = completedOccurrences(alarms: records, tasks: tasks, completions: completions)
        let location = PrayerLocation.load()
        // Do not disturb turns rings into notifications. If those aren't allowed, it is ignored: better a ring
        // than nothing at all.
        let quiet = await AlarmNotifier.isAllowed() ? QuietSettings.load() : nil
        // Ringing alarms go through AlarmKit; "notification only" ones are plain local notifications.
        await AlarmScheduler.replan(alarms: alarms.filter { $0.delivery == .alarm }, location: location, completed: completed, quiet: quiet)
        await AlarmNotifier.replan(alarms: alarms, location: location, completed: completed, quiet: quiet)
    }
}
