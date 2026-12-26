import Foundation
import HabitCore
import SwiftData
import UIKit

/// Stores photos picked for image blocks inside the app's Documents folder (private to the app, kept in backups).
enum PageImageStore {
    static var folder: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("PageImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Saves JPEG data and returns the file name to keep in the block.
    static func save(_ image: UIImage) -> String? {
        guard let data = image.jpegData(compressionQuality: 0.8) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    static func load(_ name: String) -> UIImage? {
        guard !name.isEmpty else { return nil }
        return UIImage(contentsOfFile: folder.appendingPathComponent(name).path)
    }

    static func remove(_ name: String) {
        guard !name.isEmpty else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }
}

@MainActor
enum PageActions {
    // MARK: - Creating

    static func create(_ definition: PageDefinition, in context: ModelContext, existing: [PageRecord], today: DayKey) -> PageRecord {
        var page = definition
        page.anchorDay = today
        let order = (existing.map(\.sortOrder).max() ?? -1) + 1
        let record = PageRecord(definition: page, sortOrder: order)
        context.insert(record)
        try? context.save()
        NotificationCenter.default.post(name: .achievementsNeedSync, object: nil)
        return record
    }

    /// A page made from a template (built-in or saved): fresh ids, no schedule, not pinned.
    static func instantiate(_ template: PageDefinition) -> PageDefinition {
        var page = template
        page.id = UUID()
        page.schedule = nil
        page.isMainTask = false
        page.pinnedToHome = false
        page.tabs = template.tabs.map { tab in
            PageTab(name: tab.name, blocks: tab.blocks.clonedWithNewIDs())
        }
        return page
    }

    /// Copies a page into the "قوالبي" list (structure only).
    static func saveAsTemplate(_ page: PageDefinition, in context: ModelContext) {
        var copy = instantiate(page)
        copy.name = page.name
        let record = PageRecord(definition: copy, isTemplate: true)
        context.insert(record)
        try? context.save()
    }

    // MARK: - Saving + linking to alarms and tasks

    /// Writes the page and keeps its alarm and main task in step with its schedule.
    /// Past days are never rewritten: if the schedule changes and the task has history,
    /// the old task stops today and a new one starts.
    static func save(
        _ page: PageDefinition,
        record: PageRecord,
        alarms: [AlarmRecord],
        tasks: [TaskRecord],
        completions: [CompletionRecord],
        context: ModelContext,
        today: DayKey
    ) {
        // A page that was deleted meanwhile must not get its alarm and task back.
        guard exists(pageID: page.id, context: context) else { return }
        record.definition = page
        syncLinks(page, alarms: alarms, tasks: tasks, completions: completions, context: context, today: today)
        try? context.save()
        Task { @MainActor in await AlarmActions.requestAndReplan() }
    }

    static func exists(pageID id: UUID, context: ModelContext) -> Bool {
        let descriptor = FetchDescriptor<PageRecord>(predicate: #Predicate { $0.id == id })
        return ((try? context.fetchCount(descriptor)) ?? 0) > 0
    }

    static func syncLinks(
        _ page: PageDefinition,
        alarms: [AlarmRecord],
        tasks: [TaskRecord],
        completions: [CompletionRecord],
        context: ModelContext,
        today: DayKey
    ) {
        // The alarm: same schedule as the page; the owner may switch it off in the Alarms list.
        let linkedAlarm = alarms.first { $0.linkedPageID == page.id }
        if let rule = PageLogic.alarmRule(for: page, existingID: linkedAlarm?.id ?? UUID()) {
            if let linkedAlarm {
                var updated = rule
                updated.isEnabled = linkedAlarm.isEnabled
                updated.note = linkedAlarm.note
                linkedAlarm.apply(updated)
            } else {
                context.insert(AlarmRecord(rule: rule))
            }
        } else if let linkedAlarm {
            AlarmScheduler.cancelAll(forRule: linkedAlarm.id)
            context.delete(linkedAlarm)
        }

        // The main task.
        let active = tasks.first { $0.pageID == page.id && $0.endDay == nil && $0.parentID == nil }
        guard let schedule = page.schedule, page.isMainTask else {
            if let active { _ = TaskActions.delete(active, completions: completions, context: context, today: today) }
            return
        }
        var start = today
        if case .once(let day) = schedule.repetition { start = day }
        // The page's alarm is not itself a "main-task alarm" (the task is linked by page), so the small
        // tasks per time follow the page's own switch.
        let partsRule: AlarmRule? = PageLogic.alarmRule(for: page).map { rule in
            var copy = rule
            copy.isMainTask = true
            return copy
        }

        guard let active else {
            let order = (tasks.map(\.sortOrder).max() ?? -1) + 1
            let task = insertTask(page, schedule: schedule, start: start, order: order, notes: "", context: context)
            AlarmActions.syncSlotParts(of: task, rule: partsRule, tasks: tasks, completions: completions, context: context, today: today)
            return
        }
        let hasHistory = active.hasHistory(tasks: tasks, completions: completions)
        let scheduleChanged = active.kind != .main || active.repetition != schedule.repetition
        if hasHistory && scheduleChanged {
            active.endDay = today
            active.pageID = nil
            AlarmActions.syncSlotParts(of: active, rule: nil, tasks: tasks, completions: completions, context: context, today: today)
            let task = insertTask(page, schedule: schedule, start: start, order: active.sortOrder, notes: active.notes, context: context)
            AlarmActions.syncSlotParts(of: task, rule: partsRule, tasks: tasks, completions: completions, context: context, today: today)
        } else {
            active.title = page.name
            active.time = schedule.time
            active.extraPrayers = schedule.extraPrayers
            active.extraClockTimes = schedule.time.isPrayerBased ? [] : schedule.extraClockTimes
            active.routineEnd = schedule.endDay
            active.kind = .main
            active.repetition = schedule.repetition
            if case .once(let day) = schedule.repetition {
                active.startDay = day
            } else {
                active.startDay = min(active.startDay, today)
            }
            AlarmActions.syncSlotParts(of: active, rule: partsRule, tasks: tasks, completions: completions, context: context, today: today)
        }
    }

    @discardableResult
    private static func insertTask(_ page: PageDefinition, schedule: PageSchedule, start: DayKey, order: Int, notes: String, context: ModelContext) -> TaskRecord {
        let task = TaskRecord(title: page.name, kind: .main, repetition: schedule.repetition, startDay: start, notes: notes, sortOrder: order)
        task.pageID = page.id
        task.time = schedule.time
        task.extraPrayers = schedule.extraPrayers
        task.extraClockTimes = schedule.time.isPrayerBased ? [] : schedule.extraClockTimes
        task.routineEnd = schedule.endDay
        context.insert(task)
        return task
    }

    // MARK: - Deleting

    /// Deletes a page by id, reading everything fresh from the store.
    static func delete(pageID: UUID, everything: Bool, context: ModelContext, today: DayKey) {
        let records = (try? context.fetch(FetchDescriptor<PageRecord>())) ?? []
        guard let target = records.first(where: { $0.id == pageID }) else { return }
        delete(
            target, everything: everything,
            alarms: (try? context.fetch(FetchDescriptor<AlarmRecord>())) ?? [],
            tasks: (try? context.fetch(FetchDescriptor<TaskRecord>())) ?? [],
            completions: (try? context.fetch(FetchDescriptor<CompletionRecord>())) ?? [],
            sessions: (try? context.fetch(FetchDescriptor<PageSessionRecord>())) ?? [],
            context: context, today: today
        )
    }

    /// Removes alarms and tasks left behind by pages that no longer exist (an earlier version could bring them
    /// back after a delete). Deleting only the page clears both links, so a link to a missing page is always a leftover.
    static func repairOrphans(context: ModelContext, today: DayKey) {
        guard let pages = try? context.fetch(FetchDescriptor<PageRecord>()),
              let alarms = try? context.fetch(FetchDescriptor<AlarmRecord>()),
              let tasks = try? context.fetch(FetchDescriptor<TaskRecord>()) else { return }
        let missing = LinkRepair.missingPages(
            linked: alarms.compactMap(\.linkedPageID) + tasks.compactMap(\.pageID),
            existing: pages.filter { !$0.isTemplate }.map(\.id)
        )
        guard !missing.isEmpty else { return }
        let completions = (try? context.fetch(FetchDescriptor<CompletionRecord>())) ?? []
        for alarm in alarms {
            guard let pageID = alarm.linkedPageID, missing.contains(pageID) else { continue }
            AlarmScheduler.cancelAll(forRule: alarm.id)
            context.delete(alarm)
        }
        for task in tasks {
            guard let pageID = task.pageID, missing.contains(pageID) else { continue }
            task.pageID = nil
            if task.endDay == nil {
                _ = TaskActions.delete(task, completions: completions, context: context, today: today)
            }
        }
        try? context.save()
        Task { @MainActor in await AlarmActions.replan(container: AppEnvironment.shared.container) }
    }

    /// `everything`: also removes the page's alarm and stops its task. Otherwise they stay as ordinary
    /// alarm/task. The page's history (sessions) and photos are removed either way.
    static func delete(
        _ record: PageRecord,
        everything: Bool,
        alarms: [AlarmRecord],
        tasks: [TaskRecord],
        completions: [CompletionRecord],
        sessions: [PageSessionRecord],
        context: ModelContext,
        today: DayKey
    ) {
        let id = record.id
        for block in record.definition.allBlocks where block.kind == .image {
            PageImageStore.remove(block.imageFile)
        }
        for session in sessions where session.pageID == id { context.delete(session) }
        for alarm in alarms where alarm.linkedPageID == id {
            if everything {
                AlarmScheduler.cancelAll(forRule: alarm.id)
                context.delete(alarm)
            } else {
                alarm.linkedPageID = nil
            }
        }
        for task in tasks where task.pageID == id {
            // Unlink first: the delete below may remove the record completely.
            task.pageID = nil
            if everything && task.endDay == nil {
                _ = TaskActions.delete(task, completions: completions, context: context, today: today)
            }
        }
        context.delete(record)
        try? context.save()
        Task { @MainActor in await AlarmActions.replan(container: AppEnvironment.shared.container) }
    }

    // MARK: - Sessions

    static func finishedSessions(pageID: UUID, records: [PageSessionRecord]) -> [PageSession] {
        records.filter { $0.pageID == pageID && $0.isFinished }.compactMap(\.session)
    }

    /// Today's latest session for a tab (so reopening the page continues where he left off).
    static func latestSession(pageID: UUID, tabID: UUID, day: DayKey, records: [PageSessionRecord]) -> PageSession? {
        records
            .filter { $0.pageID == pageID && $0.tabID == tabID && $0.dayISO == day.isoString }
            .sorted { $0.startedAt < $1.startedAt }
            .last?.session
    }

    /// Saves a session, creating its record the first time. Untouched, unfinished sessions are not kept.
    static func upsert(_ session: PageSession, records: [PageSessionRecord], context: ModelContext) {
        if let existing = records.first(where: { $0.id == session.id }) {
            if session.hasNoData && !session.isFinished {
                context.delete(existing)
            } else {
                existing.apply(session)
            }
        } else if !session.hasNoData || session.isFinished {
            context.insert(PageSessionRecord(session: session))
        }
        try? context.save()
        if session.isFinished { NotificationCenter.default.post(name: .achievementsNeedSync, object: nil) }
    }

    /// What "finish session" ticks today: the page's main task, or, when it has a small task per prayer/time,
    /// the one not done yet whose time came most recently (else the first one not done). `target` is nil when
    /// everything is already done.
    static func finishTarget(
        pageID: UUID, tasks: [TaskRecord], completions: [CompletionRecord], now: Date, dayStartHour: Int
    ) -> (task: TaskRecord, target: TaskRecord?)? {
        let calendar = Calendar.app
        let today = DayKey(date: now, calendar: calendar, dayStartHour: dayStartHour)
        guard let task = tasks.first(where: {
            $0.pageID == pageID && $0.parentID == nil && $0.kind == .main && $0.spec.isScheduled(on: today, calendar: calendar)
        }) else { return nil }
        let index = DoneIndex(tasks: tasks, completions: completions, calendar: calendar)
        let done = index.done(on: today)
        if done.contains(task.id) { return (task, nil) }
        let open = index.parts(of: task, on: today).filter { !done.contains($0.id) }
        guard let first = open.first else { return (task, task) }
        let provider = PrayerLocation.load()?.provider
        var current: (part: TaskRecord, due: Date)?
        for part in open {
            guard let due = part.dueDate(on: today, provider: provider, calendar: calendar), due <= now else { continue }
            if current == nil || due > current!.due { current = (part, due) }
        }
        return (task, current?.part ?? first)
    }

    /// Completes the page's linked main task for today (or the small task of the current time), if not done yet.
    static func completeLinkedTask(
        pageID: UUID,
        tasks: [TaskRecord],
        completions: [CompletionRecord],
        context: ModelContext,
        now: Date,
        dayStartHour: Int
    ) -> CompletionOutcome? {
        let today = DayKey(date: now, calendar: Calendar.app, dayStartHour: dayStartHour)
        guard let found = finishTarget(pageID: pageID, tasks: tasks, completions: completions, now: now, dayStartHour: dayStartHour),
              let target = found.target else { return nil }
        return TaskActions.toggle(target, on: today, tasks: tasks, completions: completions, context: context, now: now, dayStartHour: dayStartHour)
    }

    /// What pressing "finish session" did to the page's linked main task, for the message shown to the user.
    enum FinishNote {
        case completed
        /// One small task (one prayer or time) of the page's task was ticked.
        case completedPart(String)
        case alreadyDone
        case noLinkedTask
    }

    static func finishNote(pageID: UUID, tasks: [TaskRecord], completions: [CompletionRecord], now: Date, dayStartHour: Int) -> FinishNote {
        guard let found = finishTarget(pageID: pageID, tasks: tasks, completions: completions, now: now, dayStartHour: dayStartHour)
        else { return .noLinkedTask }
        guard let target = found.target else { return .alreadyDone }
        return target === found.task ? .completed : .completedPart(target.title)
    }

    /// Quick-creates a secondary task (button action "إضافة مهمة فرعية").
    static func addSecondaryTask(title: String, tasks: [TaskRecord], context: ModelContext, today: DayKey) {
        let order = (tasks.map(\.sortOrder).max() ?? -1) + 1
        context.insert(TaskRecord(title: title, kind: .secondary, repetition: nil, startDay: today, sortOrder: order))
        try? context.save()
    }
}
