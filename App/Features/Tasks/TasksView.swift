import HabitCore
import SwiftData
import SwiftUI

enum EditorTarget: Identifiable {
    /// A new task; `category` is chosen beforehand when the list is filtered.
    case new(TaskKind, category: UUID? = nil)
    case edit(TaskRecord)

    var id: String {
        switch self {
        case .new(let kind, _): return "new-\(kind.rawValue)"
        case .edit(let task): return task.id.uuidString
        }
    }
}

/// Narrows the lists on the Tasks page by kind.
enum TaskFilter: Hashable {
    case all, main, secondary

    func matches(_ task: TaskRecord) -> Bool {
        switch self {
        case .all: return true
        case .main: return task.kind == .main
        case .secondary: return task.kind == .secondary
        }
    }
}

struct TasksView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.digitStyle) private var digits
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppRouter.self) private var router
    @Environment(TourController.self) private var tour
    @AppStorage(SettingsKey.dayStartHour) private var dayStartHour = 0
    @AppStorage(SettingsKey.taskShowAllTimes) private var showAllTimes = true
    @AppStorage(SettingsKey.taskFollowsNextRing) private var followsNextRing = true
    @AppStorage(SettingsKey.hasPrayerLocation) private var hasLocation = false
    @AppStorage(SettingsKey.prayerLatitude) private var latitude = 0.0
    @AppStorage(SettingsKey.prayerLongitude) private var longitude = 0.0
    @Query(sort: [SortDescriptor(\TaskRecord.sortOrder), SortDescriptor(\TaskRecord.createdAt)])
    private var tasks: [TaskRecord]
    @Query private var completions: [CompletionRecord]
    @Query private var alarms: [AlarmRecord]
    @Query(sort: [SortDescriptor(\CategoryRecord.sortOrder), SortDescriptor(\CategoryRecord.createdAt)])
    private var categories: [CategoryRecord]
    @Query private var unlocks: [AchievementUnlockRecord]
    @Query private var purchases: [PurchaseRecord]
    @Query private var rewards: [RewardRecord]

    /// A task that belongs to a custom page opens that page; any other task opens its editor.
    private func openEditor(_ task: TaskRecord) {
        if let pageID = task.pageID {
            router.openPageID = pageID
            router.selectedTab = .pages
        } else {
            editor = .edit(task)
        }
    }

    var gate = Gate()
    @State private var filter: TaskFilter = .all
    /// Not saved: the page always starts with every task, so none looks lost the next day.
    @State private var categoryFilter: CategoryFilter = .all
    @State private var showCategories = false
    @State private var now = Date()
    @State private var editor: EditorTarget?
    @State private var upcomingExpanded = false
    @State private var undoToken: TaskDeletion?
    @State private var undoDismiss: Task<Void, Never>?

    private let ticker = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        let calendar = Calendar.app
        let snapshot = ProgressSnapshot.make(
            tasks: tasks, completions: completions, now: now, dayStartHour: dayStartHour, calendar: calendar,
            extras: ProgressExtras(unlocks: unlocks, purchases: purchases, rewards: rewards)
        )
        let index = DoneIndex(tasks: tasks, completions: completions, calendar: calendar)
        let doneToday = index.done(on: snapshot.today)
        let doneEver = index.everDone
        let provider: AdhanPrayerTimes? = hasLocation ? AdhanPrayerTimes(latitude: latitude, longitude: longitude) : nil
        let mainToday = todayTasks(.main, today: snapshot.today, doneToday: doneToday, doneEver: doneEver, calendar: calendar)
        let secondaryToday = todayTasks(.secondary, today: snapshot.today, doneToday: doneToday, doneEver: doneEver, calendar: calendar)
        let categoryIDs = Set(categories.map(\.id))
        let tags = Dictionary(categories.map { ($0.id, CategoryTag($0)) }, uniquingKeysWith: { first, _ in first })
        let shows: (TaskRecord) -> Bool = { filter.matches($0) && categoryFilter.matches($0.categoryID, existing: categoryIDs) }
        let combined: [TaskRecord] = (mainToday + secondaryToday).filter(shows)
        let list: [TaskRecord] = combined.sortedByDueTime(on: snapshot.today, provider: provider, calendar: calendar)
        let upcomingAll: [TaskRecord] = upcomingTasks(.main, today: snapshot.today) + upcomingTasks(.secondary, today: snapshot.today)
        let upcoming: [TaskRecord] = upcomingAll.filter(shows).sorted { $0.startDay < $1.startDay }

        CurvedPage(title: "المهمات", scrollable: false, onAdd: { editor = newTarget }) {
            VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Picker("نوع المهمات", selection: $filter) {
                        Text("الكل").tag(TaskFilter.all)
                        Text("الرئيسية").tag(TaskFilter.main)
                        Text("الفرعية").tag(TaskFilter.secondary)
                    }
                    .pickerStyle(.segmented)
                    filterButton.gated(.categories)
                }
                if categoryFilter != .all { activeFilterChip(tags) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .animation(.easeInOut(duration: 0.2), value: categoryFilter)
            ScrollViewReader { scroller in
            List {
                Section {
                    TodayCard(
                        progress: snapshot.todayMain,
                        segments: index.segments(for: mainToday, on: snapshot.today),
                        streak: snapshot.streak.current
                    )
                    .tourTarget(.todayCard)
                    .id(TourTarget.todayCard)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)

                    LevelCard(summary: snapshot.summary)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }

                Section {
                    if list.isEmpty {
                        emptyState
                    } else {
                        ForEach(list) { task in
                            let parts = index.parts(of: task, on: snapshot.today)
                            row(task, isDone: doneToday.contains(task.id), snapshot: snapshot,
                                isTourTarget: tour.step == .completeTask && task.id == tourTaskID(in: list),
                                partsText: partsText(parts, done: doneToday, everDone: doneEver, anytime: task.repetition == nil),
                                category: task.categoryID.flatMap { tags[$0] })
                            ForEach(parts) { part in
                                partRow(part, of: task,
                                        isDone: task.repetition == nil ? doneEver.contains(part.id) : doneToday.contains(part.id),
                                        snapshot: snapshot)
                            }
                        }
                    }
                } header: {
                    Text(headerTitle)
                }
                .listRowBackground(Theme.card)

                if !upcoming.isEmpty {
                    Section {
                        DisclosureGroup(
                            isExpanded: $upcomingExpanded,
                            content: {
                                ForEach(upcoming) { task in
                                    TaskRow(
                                        title: task.title,
                                        subtitle: RepetitionText.summary(of: task.repetition, digits: digits),
                                        isDone: false,
                                        showsCheck: false,
                                        alarmTime: alarmTimeText(task),
                                        category: task.categoryID.flatMap { tags[$0] },
                                        onToggle: {},
                                        onEdit: { openEditor(task) }
                                    )
                                }
                            },
                            label: {
                                Text(digits.format(String(localized: "قادمة (\(upcoming.count))")))
                                    .foregroundStyle(Theme.textPrimary)
                            }
                        )
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, Metrics.homeRingDiameter / 2 + 8, for: .scrollContent)
            .onChange(of: tour.step) { _, step in
                withAnimation {
                    if step == .completeTask, let id = tourTaskID(in: list) { scroller.scrollTo(id, anchor: .center) }
                    if step == .seeProgress { scroller.scrollTo(TourTarget.todayCard, anchor: .top) }
                }
            }
            }
            }
        }
        .overlay(alignment: .bottom) {
            if let undoToken {
                undoToast(undoToken)
            }
        }
        .animation(.spring(duration: 0.3), value: undoToken != nil)
        .sheet(item: $editor) { target in
            TaskEditorView(target: target)
                .appRoot()
        }
        .sheet(isPresented: $showCategories) {
            CategoryFilterSheet(filter: $categoryFilter, tasks: tasks)
                .appRoot()
        }
        .onChange(of: categoryIDs) { _, ids in categoryFilter = categoryFilter.valid(existing: ids) }
        .sensoryFeedback(.success, trigger: doneToday.count) { old, new in new > old }
        .onReceive(ticker) { now = $0 }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = Date() }
        }
    }

    /// The row the tour asks to tick: the task made in it, or the first one after coming back.
    private func tourTaskID(in list: [TaskRecord]) -> UUID? {
        list.first { $0.id == tour.createdTaskID }?.id ?? list.first?.id
    }

    // MARK: - Category filter

    /// A new task takes the kind and the category being shown.
    private var newTarget: EditorTarget {
        var category: UUID?
        if case .only(let id) = categoryFilter { category = id }
        return .new(filter == .secondary && gate.isOpen(.secondaryTasks) ? .secondary : .main, category: category)
    }

    private var filterButton: some View {
        let isOn = categoryFilter != .all
        return Button { showCategories = true } label: {
            Label("تصفية", systemImage: isOn ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.subheadline.bold())
                .foregroundStyle(isOn ? Color.white : Theme.primaryStrong)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(isOn ? Theme.primaryStrong : Theme.primaryStrong.opacity(0.15), in: Capsule())
                .frame(minHeight: 44)
        }
        .buttonStyle(.bounce)
        .fixedSize()
    }

    /// Says which category is shown; tapping it shows every task again.
    private func activeFilterChip(_ tags: [UUID: CategoryTag]) -> some View {
        var tag: CategoryTag?
        if case .only(let id) = categoryFilter { tag = tags[id] }
        return HStack {
            Button { categoryFilter = .all } label: {
                HStack(spacing: 8) {
                    Image(systemName: tag?.symbol ?? "tag.slash.fill").foregroundStyle(tag?.color ?? Theme.textSecondary)
                    Text(tag?.name ?? String(localized: "بدون تصنيف")).foregroundStyle(Theme.textPrimary)
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textSecondary)
                }
                .font(.subheadline.bold())
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Theme.card, in: Capsule())
            }
            .buttonStyle(.bounce)
            .accessibilityHint(Text("اضغط لإزالة التصفية"))
            Spacer(minLength: 0)
        }
    }

    // MARK: - Rows

    /// "٢ من ٣" for a big task, nil for an ordinary one.
    private func partsText(_ parts: [TaskRecord], done: Set<UUID>, everDone: Set<UUID>, anytime: Bool) -> String? {
        guard !parts.isEmpty else { return nil }
        let count = parts.filter { (anytime ? everDone : done).contains($0.id) }.count
        return digits.format(String(localized: "\(count) من \(parts.count)"))
    }

    /// A small task under its big task: tick it here; editing goes through the big task.
    private func partRow(_ part: TaskRecord, of parent: TaskRecord, isDone: Bool, snapshot: ProgressSnapshot) -> some View {
        TaskRow(
            title: part.title,
            subtitle: "",
            isDone: isDone,
            alarmTime: alarmTimeText(part),
            isPart: true,
            onToggle: { toggle(part, snapshot: snapshot) },
            onEdit: { openEditor(parent) }
        )
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                toggle(part, snapshot: snapshot)
            } label: {
                Label(isDone ? "إلغاء" : "تم", systemImage: isDone ? "arrow.uturn.backward" : "checkmark")
            }
            .tint(Theme.primary)
        }
    }

    private func row(_ task: TaskRecord, isDone: Bool, snapshot: ProgressSnapshot, isTourTarget: Bool = false, partsText: String? = nil, category: CategoryTag? = nil) -> some View {
        TaskRow(
            title: task.title,
            subtitle: RepetitionText.summary(of: task.repetition, digits: digits),
            isDone: isDone,
            alarmTime: alarmTimeText(task),
            partsText: partsText,
            category: category,
            isTourTarget: isTourTarget,
            onToggle: { toggle(task, snapshot: snapshot) },
            onEdit: { openEditor(task) }
        )
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                toggle(task, snapshot: snapshot)
            } label: {
                Label(isDone ? "إلغاء" : "تم", systemImage: isDone ? "arrow.uturn.backward" : "checkmark")
            }
            .tint(Theme.primary)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                showUndo(AlarmActions.deleteTask(task, alarms: alarms, completions: completions, context: context, today: snapshot.today))
            } label: {
                Label("حذف", systemImage: "trash")
            }
            Button {
                openEditor(task)
            } label: {
                Label("تعديل", systemImage: "pencil")
            }
            .tint(Theme.textSecondary)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Text(categoryFilter != .all ? "ما فيه مهمات من هذا التصنيف اليوم" : filter == .secondary ? "ما عندك مهمات فرعية اليوم" : (filter == .main ? "ما عندك مهمات رئيسية اليوم — أضف أول مهمة" : "ما عندك مهمات اليوم — أضف أول مهمة"))
                .font(.body)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button("إضافة مهمة") { editor = newTarget }
                .buttonStyle(.bouncePillProminent)
                .font(.headline)
            if categoryFilter != .all {
                Button("شيل التصفية") { categoryFilter = .all }
                    .buttonStyle(.bouncePill)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    /// "7:30 ص" for a clock alarm; for a prayer alarm today's resolved time(s), or its wording without a location.
    private func alarmTimeText(_ task: TaskRecord) -> String? {
        let calendar = Calendar.app
        let provider: AdhanPrayerTimes? = hasLocation ? AdhanPrayerTimes(latitude: latitude, longitude: longitude) : nil
        return TaskTimeText.text(
            for: task, on: DayKey(date: now, calendar: calendar), provider: provider, calendar: calendar,
            now: now, showAll: showAllTimes, followsNextRing: followsNextRing, digits: digits
        )
    }

    // MARK: - Undo

    private func undoToast(_ token: TaskDeletion) -> some View {
        HStack(spacing: 12) {
            Text("تم حذف المهمة")
                .font(.subheadline.bold())
                .foregroundStyle(Theme.textPrimary)
            Button("تراجع") {
                AlarmActions.undoDeleteTask(token, context: context)
                undoDismiss?.cancel()
                undoToken = nil
            }
            .font(.subheadline.bold())
            .foregroundStyle(Theme.primaryStrong)
            .buttonStyle(.bounce)
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 18)
        .background(Theme.card, in: Capsule())
        .shadow(color: Color.black.opacity(0.18), radius: 8, y: 3)
        .padding(.bottom, 56)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func showUndo(_ token: TaskDeletion) {
        undoToken = token
        AccessibilityNotification.Announcement(String(localized: "تم حذف المهمة")).post()
        undoDismiss?.cancel()
        undoDismiss = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { undoToken = nil }
        }
    }

    // MARK: - Data

    private func toggle(_ task: TaskRecord, snapshot: ProgressSnapshot) {
        let outcome = TaskActions.toggle(
            task,
            on: snapshot.today,
            tasks: tasks,
            completions: completions,
            context: context,
            now: Date(),
            dayStartHour: dayStartHour
        )
        router.celebrate(outcome)
    }

    /// Tasks shown today: scheduled ones, plus "anytime" secondary tasks that are not finished yet.
    private func todayTasks(
        _ kind: TaskKind,
        today: DayKey,
        doneToday: Set<UUID>,
        doneEver: Set<UUID>,
        calendar: Calendar
    ) -> [TaskRecord] {
        tasks.topLevel.filter { task in
            guard task.kind == kind else { return false }
            if task.repetition == nil {
                if let end = task.endDay, today >= end { return false }
                return !doneEver.contains(task.id) || doneToday.contains(task.id)
            }
            return task.spec.isScheduled(on: today, calendar: calendar)
        }
    }

    private var headerTitle: LocalizedStringKey {
        switch filter {
        case .all: return "مهمات اليوم"
        case .main: return "مهمات اليوم الرئيسية"
        case .secondary: return "مهمات اليوم الفرعية"
        }
    }

    /// One-off tasks dated after today.
    private func upcomingTasks(_ kind: TaskKind, today: DayKey) -> [TaskRecord] {
        tasks.topLevel
            .filter { task in
                guard task.kind == kind, task.endDay == nil, case .once(let day)? = task.repetition else { return false }
                return day > today
            }
            .sorted { $0.startDay < $1.startDay }
    }
}
