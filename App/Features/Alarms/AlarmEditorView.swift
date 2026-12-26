import HabitCore
import SwiftData
import SwiftUI

enum AlarmEditorTarget: Identifiable {
    case new
    case edit(AlarmRecord)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let alarm): return alarm.id.uuidString
        }
    }
}

struct AlarmEditorView: View {
    let target: AlarmEditorTarget

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.digitStyle) private var digits
    @Environment(AppRouter.self) private var router
    private var gate = Gate()
    @AppStorage(SettingsKey.hasPrayerLocation) private var hasLocation = false
    @Query private var allTasks: [TaskRecord]
    @Query private var completions: [CompletionRecord]

    enum TimeKind: Hashable { case clock, prayer }
    enum RepeatKind: Hashable { case once, weekly, monthly }

    @State private var title = ""
    @State private var note = ""
    @State private var timeKind: TimeKind = .clock
    @State private var clockTime = Date()
    @State private var prayers: Set<Prayer> = [.fajr]
    @State private var hasEnd = false
    @State private var endDate = Calendar.app.date(byAdding: .day, value: 2, to: Date()) ?? Date()
    @State private var direction: Direction = .before
    @State private var offsetHours = 0
    @State private var offsetMinutes = 30
    @State private var repeatKind: RepeatKind = .weekly
    @State private var date = Date()
    @State private var weekdays: Set<Weekday> = Set(Weekday.allCases)
    @State private var monthDays: Set<Int> = [1]
    @State private var isMainTask = false
    /// Category of the linked main task.
    @State private var categoryID: UUID?
    @State private var categoryLoaded = false
    @State private var delivery: AlarmDelivery = .alarm
    @State private var challenge: AlarmChallenge?
    @State private var stopDestination: StopDestination?
    @State private var showUnlinkDialog = false
    /// More clock times each day (clock alarms).
    @State private var extraClockTimes: [ClockTime] = []
    /// Main-task alarm with several times: each time is a small task.
    @State private var splitIntoParts = false
    /// The owner's choices for each of those small tasks.
    @State private var slotCustom: [String: SlotCustom] = [:]

    init(target: AlarmEditorTarget) {
        self.target = target
        let calendar = Calendar.app
        if case .new = target {
            _clockTime = State(initialValue: Date())
        }
        guard case .edit(let alarm) = target else { return }
        _title = State(initialValue: alarm.title)
        _note = State(initialValue: alarm.note)
        _isMainTask = State(initialValue: alarm.isMainTask)
        _delivery = State(initialValue: alarm.delivery)
        _challenge = State(initialValue: alarm.challenge)
        _stopDestination = State(initialValue: alarm.stopDestination)
        _extraClockTimes = State(initialValue: alarm.extraClockTimes)
        _splitIntoParts = State(initialValue: alarm.splitIntoParts)
        _slotCustom = State(initialValue: alarm.slotCustom)
        switch alarm.time {
        case let .clock(hour, minute):
            _timeKind = State(initialValue: .clock)
            _clockTime = State(initialValue: calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date())
        case let .prayer(prayer, direction, hours, minutes):
            _timeKind = State(initialValue: .prayer)
            _prayers = State(initialValue: Set(alarm.rule.prayers.isEmpty ? [prayer] : alarm.rule.prayers))
            _direction = State(initialValue: direction)
            _offsetHours = State(initialValue: hours)
            _offsetMinutes = State(initialValue: minutes)
        }
        if let end = alarm.endDay {
            _hasEnd = State(initialValue: true)
            _endDate = State(initialValue: calendar.date(from: DateComponents(year: end.year, month: end.month, day: end.day)) ?? Date())
        }
        switch alarm.repetition {
        case .once(let day):
            _repeatKind = State(initialValue: .once)
            _date = State(initialValue: calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) ?? Date())
        case .weekly(let days):
            _repeatKind = State(initialValue: .weekly)
            _weekdays = State(initialValue: days)
        case .monthly(let days):
            _repeatKind = State(initialValue: .monthly)
            _monthDays = State(initialValue: days)
        }
    }

    private var isEditing: Bool {
        if case .edit = target { return true }
        return false
    }

    private var canSave: Bool {
        if timeKind == .prayer && prayers.isEmpty { return false }
        switch repeatKind {
        case .weekly: return !weekdays.isEmpty
        case .monthly: return !monthDays.isEmpty
        case .once: return true
        }
    }

    private var timeSpec: TimeSpec {
        switch timeKind {
        case .clock:
            let parts = Calendar.app.dateComponents([.hour, .minute], from: clockTime)
            return .clock(hour: parts.hour ?? 7, minute: parts.minute ?? 0)
        case .prayer:
            return .prayer(orderedPrayers.first ?? .fajr, direction, hours: offsetHours, minutes: offsetMinutes)
        }
    }

    private var orderedPrayers: [Prayer] { Prayer.allCases.filter { prayers.contains($0) } }

    /// The alarm as it would be saved right now (used for the live wording under the prayer controls).
    private var previewRule: AlarmRule {
        AlarmRule(
            title: "", repetition: .daily, time: timeSpec, extraPrayers: Array(orderedPrayers.dropFirst()),
            extraClockTimes: timeKind == .clock ? extraClockTimes : []
        )
    }

    private var mainClock: ClockTime {
        let parts = Calendar.app.dateComponents([.hour, .minute], from: clockTime)
        return ClockTime(hour: parts.hour ?? 7, minute: parts.minute ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("نوع التوقيت", selection: $timeKind) {
                        Text("توقيت عادي").tag(TimeKind.clock)
                        Text("الصلاة").tag(TimeKind.prayer)
                    }
                    .pickerStyle(.segmented)

                    switch timeKind {
                    case .clock:
                        DatePicker("الوقت", selection: $clockTime, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            .frame(maxWidth: .infinity)
                        ExtraClockTimesRows(times: $extraClockTimes, mainTime: mainClock)
                    case .prayer:
                        prayerControls
                    }
                }

                Section("التكرار") {
                    Picker("التكرار", selection: gate.guarded($repeatKind, router: router) { $0 == .monthly ? .monthly : nil }) {
                        Text("مرة واحدة").tag(RepeatKind.once)
                        Text("أسبوعي").tag(RepeatKind.weekly)
                        Text(gate.label(String(localized: "شهري"), .monthly)).tag(RepeatKind.monthly)
                    }
                    .pickerStyle(.segmented)
                    repeatDetails
                }

                if repeatKind != .once {
                    GatedSection(feature: .routineEnd, inUse: hasEnd) {
                    Section {
                        Toggle("نهاية الروتين", isOn: $hasEnd.animation())
                        if hasEnd {
                            DatePicker(
                                "آخر يوم يرن فيه",
                                selection: $endDate,
                                in: Calendar.app.startOfDay(for: Date())...Date.distantFuture,
                                displayedComponents: .date
                            )
                        }
                    } footer: {
                        Text(hasEnd
                             ? "التنبيه (والمهمة المرتبطة فيه) يوقف بعد هذا اليوم تلقائياً."
                             : "بدون نهاية: يستمر يرن لين تحذفه أو توقفه.")
                    }
                    }
                }

                DeliveryPicker(delivery: $delivery)
                ChallengeSection(challenge: $challenge, destination: $stopDestination, delivery: delivery)

                Section {
                    TextField("اسم التنبيه", text: $title)
                    TextField("ملاحظة (اختياري)", text: $note, axis: .vertical)
                        .lineLimit(1...3)
                }

                Section {
                    Toggle("هل هذا التنبيه لمهمة رئيسية؟", isOn: $isMainTask)
                } footer: {
                    Text(isMainTask
                         ? "تنضاف مهمة رئيسية بنفس الاسم والتكرار، وتكمّلها من التطبيق."
                         : "التنبيه العادي يرن فقط، وما يرتبط بالمهمات.")
                }

                if isMainTask {
                    GatedSection(feature: .categories, inUse: categoryID != nil) { CategorySection(categoryID: $categoryID) }
                    PartsSwitchSection(isOn: $splitIntoParts, rule: previewRule, customs: $slotCustom)
                }
            }
            .onAppear {
                guard !categoryLoaded else { return }
                categoryLoaded = true
                if case .edit(let alarm) = target {
                    categoryID = allTasks.first { $0.alarmID == alarm.id && $0.endDay == nil && $0.parentID == nil }?.categoryID
                }
            }
            .navigationTitle(isEditing ? "تعديل التنبيه" : "تنبيه جديد")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") { save() }
                        .disabled(!canSave)
                }
            }
            .confirmationDialog("المهمة المرتبطة بهذا التنبيه", isPresented: $showUnlinkDialog, titleVisibility: .visible) {
                Button("حذف المهمة", role: .destructive) { commit(deleteLinkedTask: true) }
                Button("إبقاؤها كمهمة عادية") { commit(deleteLinkedTask: false) }
                Button("إلغاء", role: .cancel) {}
            } message: {
                Text("هذا التنبيه كان مرتبطاً بمهمة رئيسية. وش تبي نسوي فيها؟")
            }
        }
    }

    // MARK: - Pieces

    @ViewBuilder
    private var prayerControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(gate.isOpen(.severalTimes) ? "الصلاة (تقدر تختار أكثر من وحدة)" : "الصلاة")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                ForEach(Prayer.allCases, id: \.self) { prayer in
                    ChoiceChip(label: AlarmText.name(of: prayer), isSelected: prayers.contains(prayer)) {
                        if prayers.contains(prayer) {
                            prayers.remove(prayer)
                        } else if !prayers.isEmpty, !gate.isOpen(.severalTimes) {
                            // One prayer only: choosing another replaces it.
                            if prayers.count == 1 { prayers = [prayer] } else { router.showLocked(.severalTimes) }
                        } else {
                            prayers.insert(prayer)
                        }
                    }
                }
            }
        }
        if !gate.isOpen(.severalTimes) { LockedRow(feature: .severalTimes) }
        Picker("متى", selection: $direction) {
            Text("قبل").tag(Direction.before)
            Text("بعد").tag(Direction.after)
        }
        .pickerStyle(.segmented)
        Picker("الساعات", selection: $offsetHours) {
            ForEach(0...23, id: \.self) { Text(digits.format($0)).tag($0) }
        }
        Picker("الدقائق", selection: $offsetMinutes) {
            ForEach(0...59, id: \.self) { Text(digits.format($0)).tag($0) }
        }
        Text(AlarmText.summary(of: previewRule, digits: digits))
            .font(.callout.bold())
            .foregroundStyle(Theme.primaryStrong)
        if !hasLocation {
            NavigationLink {
                PrayerSettingsView()
            } label: {
                Label("حدد موقعك لتُحسب أوقات الصلاة", systemImage: "location.slash")
            }
        }
    }

    @ViewBuilder
    private var repeatDetails: some View {
        switch repeatKind {
        case .once:
            DatePicker(
                "التاريخ",
                selection: $date,
                in: (isEditing ? Date.distantPast : Calendar.app.startOfDay(for: Date()))...Date.distantFuture,
                displayedComponents: .date
            )
        case .weekly:
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                    ForEach(Weekday.allCases, id: \.self) { weekday in
                        ChoiceChip(label: RepetitionText.name(of: weekday), isSelected: weekdays.contains(weekday)) {
                            if weekdays.contains(weekday) { weekdays.remove(weekday) } else { weekdays.insert(weekday) }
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
                            if monthDays.contains(number) { monthDays.remove(number) } else { monthDays.insert(number) }
                        }
                    }
                }
                Text("إذا الشهر ما فيه اليوم المختار (مثل 31)، يرن التنبيه في آخر يوم من الشهر.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    // MARK: - Saving

    private func save() {
        if case .edit(let alarm) = target, alarm.isMainTask, !isMainTask,
           AlarmActions.hasLinkedTask(alarm, tasks: allTasks) {
            showUnlinkDialog = true
            return
        }
        commit(deleteLinkedTask: nil)
    }

    private func commit(deleteLinkedTask: Bool?) {
        let calendar = Calendar.app
        let today = DayKey(date: Date(), calendar: calendar, dayStartHour: UserDefaults.standard.integer(forKey: SettingsKey.dayStartHour))
        let repetition: Repetition
        switch repeatKind {
        case .once: repetition = .once(DayKey(date: date, calendar: calendar))
        case .weekly: repetition = .weekly(weekdays)
        case .monthly: repetition = .monthly(monthDays)
        }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var rule = AlarmRule(
            title: trimmed.isEmpty ? String(localized: "تنبيه") : trimmed,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            isEnabled: true,
            repetition: repetition,
            time: timeSpec,
            isMainTask: isMainTask,
            extraPrayers: timeKind == .prayer ? Array(orderedPrayers.dropFirst()) : [],
            endDay: (repeatKind != .once && hasEnd) ? DayKey(date: endDate, calendar: calendar) : nil,
            delivery: delivery,
            challenge: challenge,
            stopDestination: stopDestination?.isValid == true ? stopDestination : nil,
            extraClockTimes: timeKind == .clock ? extraClockTimes : [],
            splitIntoParts: isMainTask && splitIntoParts
        )
        rule.slotCustom = SlotCustom.kept(slotCustom, for: rule.slots)

        let record: AlarmRecord
        switch target {
        case .new:
            record = AlarmRecord(rule: rule)
            context.insert(record)
        case .edit(let alarm):
            rule.id = alarm.id
            alarm.apply(rule)
            record = alarm
        }
        try? context.save()

        if rule.isMainTask {
            AlarmActions.syncLinkedTask(for: record, categoryID: categoryID, tasks: allTasks, completions: completions, context: context, today: today)
        } else if let deleteLinkedTask {
            AlarmActions.unlinkTask(of: record, deleteTask: deleteLinkedTask, tasks: allTasks, completions: completions, context: context, today: today)
        }

        Task { @MainActor in await AlarmActions.requestAndReplan() }
        dismiss()
    }
}
