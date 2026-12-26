import HabitCore
import SwiftData
import SwiftUI

/// A small task as it is being edited: `existingID` is set for one that is already saved.
struct PartDraft: Identifiable, Equatable {
    var id = UUID()
    var existingID: UUID?
    var title: String
    var custom = SlotCustom()
}

struct TaskEditorView: View {
    let target: EditorTarget

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.digitStyle) private var digits
    @Environment(AppRouter.self) private var router
    @Environment(TourController.self) private var tour
    private var gate = Gate()
    @AppStorage(SettingsKey.dayStartHour) private var dayStartHour = 0
    @Query private var completions: [CompletionRecord]
    @Query private var allTasks: [TaskRecord]
    @Query private var alarms: [AlarmRecord]

    enum ScheduleType: Hashable {
        case once, weekly, monthly, anytime
    }

    @State private var title = ""
    @State private var kind: TaskKind = .main
    @State private var scheduleType: ScheduleType = .once
    @State private var date = Date()
    @State private var weekdays: Set<Weekday> = Set(Weekday.allCases)
    @State private var monthDays: Set<Int> = [1]
    @State private var notes = ""
    @State private var categoryID: UUID?
    // The alarm made from inside the task (time, prayers, ringing or notification only).
    @State private var alarmEnabled = false
    @State private var alarmSchedule = PageSchedule(repetition: .daily, time: .currentClock())
    /// The alarm already linked to the task being edited.
    @State private var linkedAlarm: AlarmRecord?
    @State private var alarmLoaded = false
    /// "Block my chosen apps from the alarm's time until this task is done" (main tasks with an alarm only).
    @State private var blocksApps = false
    /// Small tasks: when there are any, this is a big task that is done when all of them are.
    @State private var parts: [PartDraft] = []
    @State private var partsLoaded = false
    /// The small task whose choices are open.
    @State private var customizing: PartDraft.ID?

    init(target: EditorTarget) {
        self.target = target
        switch target {
        case .new(let kind, let category):
            _kind = State(initialValue: kind)
            _categoryID = State(initialValue: category)
        case .edit(let task):
            _title = State(initialValue: task.title)
            _kind = State(initialValue: task.kind)
            _notes = State(initialValue: task.notes)
            _categoryID = State(initialValue: task.categoryID)
            _blocksApps = State(initialValue: task.blocksApps)
            switch task.repetition {
            case nil:
                _scheduleType = State(initialValue: .anytime)
            case .once(let day)?:
                _scheduleType = State(initialValue: .once)
                let parts = DateComponents(year: day.year, month: day.month, day: day.day)
                _date = State(initialValue: Calendar.app.date(from: parts) ?? Date())
            case .weekly(let days)?:
                _scheduleType = State(initialValue: .weekly)
                _weekdays = State(initialValue: days)
            case .monthly(let days)?:
                _scheduleType = State(initialValue: .monthly)
                _monthDays = State(initialValue: days)
            }
        }
    }

    private var isEditing: Bool {
        if case .edit = target { return true }
        return false
    }

    private var canSave: Bool {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch scheduleType {
        case .weekly: return !weekdays.isEmpty
        case .monthly: return !monthDays.isEmpty
        case .once, .anytime: return true
        }
    }

    /// New one-off tasks can't be dated in the past.
    private var dateRange: ClosedRange<Date> {
        let lower = isEditing ? Date.distantPast : Calendar.app.startOfDay(for: Date())
        return lower...Date.distantFuture
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
            Form {
                Section {
                    TextField("اسم المهمة", text: $title)
                        .tourTarget(.taskName)
                        .id(TourTarget.taskName)
                }

                Section("النوع") {
                    Picker("النوع", selection: gate.guarded($kind, router: router) { $0 == .secondary ? .secondaryTasks : nil }) {
                        Text("رئيسية").tag(TaskKind.main)
                        Text(gate.label(String(localized: "فرعية"), .secondaryTasks)).tag(TaskKind.secondary)
                    }
                    .pickerStyle(.segmented)
                    .disabled(linkedAlarm != nil)
                    Text(linkedAlarm != nil
                         ? "المهمة مرتبطة بتنبيه، فنوعها ثابت (رئيسية)."
                         : (kind == .main
                            ? "الرئيسية تحسب في الستريك وتظهر في شريط يومك."
                            : "الفرعية تعطي نفس الخبرة، لكن ما تأثر على الستريك."))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }

                GatedSection(feature: .categories, inUse: categoryID != nil) { CategorySection(categoryID: $categoryID) }

                Section("التكرار") {
                    Picker("التكرار", selection: gate.guarded($scheduleType, router: router) { $0 == .monthly ? .monthly : nil }) {
                        Text("مرة واحدة").tag(ScheduleType.once)
                        Text("أسبوعي").tag(ScheduleType.weekly)
                        Text(gate.label(String(localized: "شهري"), .monthly)).tag(ScheduleType.monthly)
                        if kind == .secondary {
                            Text("بدون موعد").tag(ScheduleType.anytime)
                        }
                    }
                    .pickerStyle(.segmented)
                    .tourTarget(.repetition)
                    .id(TourTarget.repetition)
                    scheduleDetails
                }

                if alarmAllowed {
                    Section {
                        Toggle("إنشاء تنبيه لهذه المهمة", isOn: $alarmEnabled.animation())
                            .tourTarget(.alarmSwitch)
                            .id(TourTarget.alarmSwitch)
                    } footer: {
                        Text(alarmFooter)
                    }
                    if alarmEnabled {
                        ScheduleFields(
                            schedule: $alarmSchedule, timeOnly: true, timeTitle: "وقت التنبيه",
                            allowsSeveralClockTimes: true, showsPartsSwitch: kind == .main
                        )
                        if kind == .main {
                            GatedSection(feature: .appBlock, inUse: blocksApps) {
                            Section {
                                Toggle("اقفل التطبيقات لين أخلصها", isOn: $blocksApps)
                            } footer: {
                                Text("من وقت التنبيه، إذا فتحت تطبيق من اللي اخترتها في أتمتة الاختصارات تطلع لك شاشة تخليك تخلّص المهمة أول. التفاصيل في الإعدادات ← قفل التطبيقات.")
                            }
                            }
                        }
                    }
                }

                GatedSection(feature: .smallTasks, inUse: !parts.isEmpty) { partsSection }

                Section("ملاحظات") {
                    TextField("ملاحظات (اختياري)", text: $notes, axis: .vertical)
                        .lineLimit(1...4)
                }
            }
            .onAppear {
                loadLinkedAlarm()
                loadParts()
            }
            .onChange(of: tour.step) { _, step in followTour(step, scroller) }
            }
            .navigationTitle(isEditing ? "تعديل المهمة" : "مهمة جديدة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") { save() }
                        .disabled(!canSave)
                        .tourTarget(.saveButton)
                }
            }
            .navigationDestination(item: $customizing) { id in
                if let index = parts.firstIndex(where: { $0.id == id }) {
                    SmallTaskOptionsView(
                        name: parts[index].title.isEmpty ? String(localized: "مهمة صغيرة") : parts[index].title, slotTime: nil,
                        custom: Binding(
                            get: { parts.first { $0.id == id }?.custom ?? SlotCustom() },
                            set: { value in
                                if let i = parts.firstIndex(where: { $0.id == id }) { parts[i].custom = value }
                            }
                        )
                    )
                }
            }
            .onChange(of: kind) { _, newKind in
                if newKind == .main && scheduleType == .anytime { scheduleType = .once }
            }
        }
        .tourHost(isEditor: true)
        .onAppear { if !isEditing { tour.report(.editorOpened) } }
        .onDisappear { if !isEditing { tour.report(.editorClosed) } }
        .onChange(of: title, initial: true) { _, title in
            tour.hasName = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        .onChange(of: tour.pickedName) { _, name in
            guard let name else { return }
            title = name
            tour.pickedName = nil
            tour.report(.next)
        }
        .onChange(of: scheduleType) { _, type in if type == .weekly { tour.report(.weeklyChosen) } }
        .onChange(of: alarmEnabled) { _, on in if on { tour.report(.alarmOn) } }
        .onChange(of: alarmSchedule.time.isPrayerBased) { _, prayer in if prayer { tour.report(.prayerChosen) } }
    }

    /// Brings the tour's target into view, and passes a step that is already done.
    private func followTour(_ step: TourStep?, _ scroller: ScrollViewProxy) {
        guard let step, step.isInEditor else { return }
        if step == .repeatTask, scheduleType == .weekly { tour.report(.weeklyChosen) }
        if step == .turnAlarmOn, alarmEnabled { tour.report(.alarmOn) }
        guard let target = step.target, target != .saveButton else { return }
        Task { @MainActor in
            // The keyboard closes, or the alarm's fields appear, first.
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation { scroller.scrollTo(target, anchor: .center) }
        }
    }

    // MARK: - Small tasks

    private var partsSection: some View {
        Section {
            ForEach($parts) { $part in
                HStack(spacing: 10) {
                    Image(systemName: "circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("مهمة صغيرة", text: $part.title)
                        if part.custom.hasOwnAlarm {
                            Text(SmallTaskText.summary(part.custom, typed: true, digits: digits))
                                .font(.caption)
                                .foregroundStyle(Theme.primaryStrong)
                        }
                    }
                    if scheduleType != .anytime {
                        Button {
                            if gate.isOpen(.smallTaskOptions) || !part.custom.isDefault {
                                customizing = part.id
                            } else {
                                router.showLocked(.smallTaskOptions)
                            }
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .foregroundStyle(Theme.primaryStrong)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bounce)
                        .accessibilityLabel(Text("تخصيص المهمة الصغيرة"))
                    }
                }
            }
            .onDelete { parts.remove(atOffsets: $0) }
            Button {
                parts.append(PartDraft(title: ""))
            } label: {
                Label("أضف مهمة صغيرة", systemImage: "plus.circle.fill")
                    .frame(minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.bounce)
            .foregroundStyle(Theme.primaryStrong)
        } header: {
            Text("المهمات الصغيرة")
        } footer: {
            Text(parts.isEmpty
                 ? digits.format(String(localized: "أضف مهمات صغيرة لو المهمة تتكون من أجزاء. كل مهمة صغيرة تعطي \(ProgressRules.xpPerTask) خبرة، ولما تخلصها كلها تاخذ \(ProgressRules.xpPerCompoundTask) خبرة زيادة."))
                 : String(localized: "المهمة الكبيرة تخلص لما تخلص كل المهمات الصغيرة. في نسبة اليوم تنحسب المهمات الصغيرة بدال الكبيرة. اسحب لليسار للحذف."))
        }
    }

    private func loadParts() {
        guard !partsLoaded else { return }
        partsLoaded = true
        guard case .edit(let task) = target else { return }
        // Small tasks made from the alarm's times are managed by the alarm, not typed here.
        parts = allTasks.parts(of: task)
            .filter { $0.endDay == nil && $0.slotKey == nil }
            .map { PartDraft(existingID: $0.id, title: $0.title, custom: $0.custom) }
    }

    /// Saves the small tasks under `saved`. When the big task was split (it had history and its schedule
    /// changed), small tasks with history stop today and a fresh copy starts under the new big task.
    private func applyParts(to saved: TaskRecord, previous: TaskRecord?, repetition: Repetition?, today: DayKey) {
        let oldParts = previous.map { allTasks.parts(of: $0).filter { $0.endDay == nil && $0.slotKey == nil } } ?? []
        let isSplit = previous != nil && previous !== saved
        var partStart = today
        if case .once(let day)? = repetition { partStart = day }

        func makePart(_ title: String, _ custom: SlotCustom, order: Int) {
            let part = TaskRecord(title: title, kind: kind, repetition: repetition, startDay: partStart, sortOrder: order)
            part.parentID = saved.id
            part.custom = custom
            context.insert(part)
        }

        var kept = Set<UUID>()
        for (order, draft) in parts.enumerated() {
            let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            guard let id = draft.existingID, let part = oldParts.first(where: { $0.id == id }) else {
                makePart(title, draft.custom, order: order)
                continue
            }
            let partHasHistory = completions.contains { $0.taskID == part.id }
            if isSplit && partHasHistory {
                makePart(title, draft.custom, order: order)   // the old one stops below with the rest of the old big task
                continue
            }
            kept.insert(part.id)
            part.parentID = saved.id
            part.title = title
            part.custom = draft.custom
            part.sortOrder = order
            part.kind = kind
            part.repetition = repetition
            if case .once(let day)? = repetition { part.startDay = day }
        }

        for part in oldParts where !kept.contains(part.id) {
            if completions.contains(where: { $0.taskID == part.id }) {
                part.endDay = today
            } else {
                context.delete(part)
            }
        }
    }

    // MARK: - Alarm of the task

    /// A task with no date has nothing to ring on; a secondary task gets its alarm only when it is created
    /// (that alarm is a normal one, edited from the Alarms page).
    private var alarmAllowed: Bool {
        scheduleType != .anytime && (kind == .main || !isEditing)
    }

    private var alarmFooter: String {
        if linkedAlarm != nil && !alarmEnabled {
            return "تطفيه يحذف التنبيه المرتبط، والمهمة تبقى."
        }
        return kind == .main
            ? "ينضاف تنبيه بنفس الاسم والتكرار ومربوط بالمهمة، ووقته يظهر تحت اسمها."
            : "ينضاف تنبيه عادي بنفس الاسم والتكرار، وما يرتبط بالمهمة. تعدّله من صفحة التنبيهات."
    }

    private func loadLinkedAlarm() {
        guard !alarmLoaded else { return }
        alarmLoaded = true
        guard case .edit(let task) = target, let id = task.alarmID,
              let alarm = alarms.first(where: { $0.id == id }) else { return }
        linkedAlarm = alarm
        alarmEnabled = true
        alarmSchedule = PageSchedule(
            repetition: alarm.repetition, time: alarm.time, extraPrayers: alarm.extraPrayers,
            endDay: alarm.endDay, delivery: alarm.delivery,
            challenge: alarm.challenge, stopDestination: alarm.stopDestination,
            extraClockTimes: alarm.extraClockTimes, splitIntoParts: alarm.splitIntoParts, slotCustom: alarm.slotCustom
        )
    }

    /// Creates, updates or removes the task's alarm after the task itself was saved.
    /// `saved` is the task that is active now (a new one when the old task had history and was split).
    private func applyAlarm(to saved: TaskRecord, previous: TaskRecord?, repetition: Repetition?, title: String) {
        let existing = previous?.alarmID.flatMap { id in alarms.first { $0.id == id } }
        // Only a main task that has an alarm can block apps; the switch resets when the alarm goes away.
        saved.blocksApps = alarmAllowed && alarmEnabled && kind == .main && repetition != nil && blocksApps

        let today = DayKey(date: Date(), calendar: Calendar.app, dayStartHour: dayStartHour)
        if let previous, previous !== saved {
            // Split (history + new schedule): the old task's per-time small tasks stop with it.
            AlarmActions.syncSlotParts(of: previous, rule: nil, tasks: allTasks, completions: completions, context: context, today: today)
        }

        guard alarmAllowed, alarmEnabled, let repetition else {
            // Switched off on purpose: the alarm goes away, the task stays.
            AlarmActions.syncSlotParts(of: saved, rule: nil, tasks: allTasks, completions: completions, context: context, today: today)
            if alarmAllowed, let existing {
                AlarmScheduler.cancelAll(forRule: existing.id)
                for task in allTasks where task.alarmID == existing.id {
                    task.alarmID = nil
                    task.time = nil
                    task.extraPrayers = []
                    task.extraClockTimes = []
                    task.slotCustomData = nil
                    task.routineEnd = nil
                }
                saved.alarmID = nil
                context.delete(existing)
                Task { @MainActor in await AlarmActions.requestAndReplan() }
            }
            return
        }

        var rule = AlarmRule(
            title: title, repetition: repetition, time: alarmSchedule.time,
            isMainTask: kind == .main, extraPrayers: alarmSchedule.extraPrayers, delivery: alarmSchedule.delivery,
            challenge: alarmSchedule.challenge,
            stopDestination: alarmSchedule.stopDestination?.isValid == true ? alarmSchedule.stopDestination : nil,
            extraClockTimes: alarmSchedule.time.isPrayerBased ? [] : alarmSchedule.extraClockTimes,
            splitIntoParts: kind == .main && alarmSchedule.splitIntoParts
        )
        rule.slotCustom = SlotCustom.kept(alarmSchedule.slotCustom, for: rule.slots)
        if let existing {
            rule.id = existing.id
            rule.isEnabled = existing.isEnabled
            rule.note = existing.note
            rule.linkedPageID = existing.linkedPageID
            if case .once = repetition { rule.endDay = nil } else { rule.endDay = existing.endDay }
            existing.apply(rule)
            if let previous, previous !== saved { previous.alarmID = nil }
        } else {
            context.insert(AlarmRecord(rule: rule))
        }
        if kind == .main {
            saved.alarmID = rule.id
            saved.copyTimes(from: rule)
        }
        AlarmActions.syncSlotParts(
            of: saved, rule: kind == .main ? rule : nil, tasks: allTasks, completions: completions, context: context, today: today
        )
        Task { @MainActor in await AlarmActions.requestAndReplan() }
    }

    // MARK: - Schedule details

    @ViewBuilder
    private var scheduleDetails: some View {
        switch scheduleType {
        case .once:
            DatePicker("التاريخ", selection: $date, in: dateRange, displayedComponents: .date)
        case .weekly:
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                    ForEach(Weekday.allCases, id: \.self) { weekday in
                        ChoiceChip(label: RepetitionText.name(of: weekday), isSelected: weekdays.contains(weekday)) {
                            if weekdays.contains(weekday) {
                                weekdays.remove(weekday)
                            } else {
                                weekdays.insert(weekday)
                            }
                        }
                    }
                }
                Button("كل يوم") { weekdays = Set(Weekday.allCases) }
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.primaryStrong)
                    .buttonStyle(.bounce)
                    .frame(minHeight: 44)
            }
        case .monthly:
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                    ForEach(1...31, id: \.self) { number in
                        ChoiceChip(label: digits.format(number), isSelected: monthDays.contains(number)) {
                            if monthDays.contains(number) {
                                monthDays.remove(number)
                            } else {
                                monthDays.insert(number)
                            }
                        }
                    }
                }
                Text("إذا الشهر ما فيه اليوم المختار (مثل 31)، تنفذ المهمة في آخر يوم من الشهر.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        case .anytime:
            Text("تظهر المهمة لين تنجزها، وما تأثر على الستريك.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - Saving

    private func save() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let calendar = Calendar.app
        let today = DayKey(date: Date(), calendar: calendar, dayStartHour: dayStartHour)

        let repetition: Repetition?
        switch scheduleType {
        case .once: repetition = .once(DayKey(date: date, calendar: calendar))
        case .weekly: repetition = .weekly(weekdays)
        case .monthly: repetition = .monthly(monthDays)
        case .anytime: repetition = nil
        }

        var start = today
        if case .once(let day)? = repetition { start = day }
        let nextOrder = (allTasks.map(\.sortOrder).max() ?? -1) + 1

        let saved: TaskRecord
        var previous: TaskRecord?
        switch target {
        case .new:
            let task = TaskRecord(title: trimmed, kind: kind, repetition: repetition, startDay: start, notes: notes, sortOrder: nextOrder)
            context.insert(task)
            saved = task
        case .edit(let task):
            previous = task
            let hasHistory = task.hasHistory(tasks: allTasks, completions: completions)
            let scheduleChanged = task.kind != kind || task.repetition != repetition
            if hasHistory && scheduleChanged {
                // Keep past days exactly as they were: stop the old task today and start a new one.
                task.endDay = today
                let newTask = TaskRecord(title: trimmed, kind: kind, repetition: repetition, startDay: start, notes: notes, sortOrder: task.sortOrder)
                context.insert(newTask)
                saved = newTask
            } else {
                task.title = trimmed
                task.kind = kind
                task.repetition = repetition
                task.notes = notes
                if case .once(let day)? = repetition {
                    task.startDay = day
                } else {
                    task.startDay = min(task.startDay, today)
                }
                saved = task
            }
        }
        saved.categoryID = categoryID
        applyParts(to: saved, previous: previous, repetition: repetition, today: today)
        applyAlarm(to: saved, previous: previous, repetition: repetition, title: trimmed)
        // Again now that the big task's alarm is settled (it may just have been removed).
        AlarmActions.syncPartAlarms(context: context)
        try? context.save()
        if tour.isRunning { tour.createdTaskID = saved.id }
        tour.report(.taskCreated)
        if parts.contains(where: { $0.custom.hasOwnAlarm }) {
            Task { @MainActor in await AlarmActions.requestAndReplan() }
        }
        dismiss()
    }
}
