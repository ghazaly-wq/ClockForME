import HabitCore
import SwiftData
import SwiftUI
import UIKit
import AlarmKit
import UserNotifications

struct AlarmsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.digitStyle) private var digits
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppRouter.self) private var router
    @AppStorage(SettingsKey.hasPrayerLocation) private var hasLocation = false
    @AppStorage(SettingsKey.prayerLatitude) private var latitude = 0.0
    @AppStorage(SettingsKey.prayerLongitude) private var longitude = 0.0
    @Query(sort: \AlarmRecord.createdAt) private var alarms: [AlarmRecord]
    @Query private var tasks: [TaskRecord]
    @Query private var completions: [CompletionRecord]
    @AppStorage(SettingsKey.dayStartHour) private var dayStartHour = 0

    @AppStorage(SettingsKey.quietSchedule) private var quietText = ""

    @State private var now = Date()
    @State private var editor: AlarmEditorTarget?
    /// A small task's alarm is edited from its big task.
    @State private var taskSheet: EditorTarget?
    @State private var authStatus: AlarmManager.AuthorizationState?
    @State private var notificationStatus: UNAuthorizationStatus?
    @State private var undoToken: DeletedAlarmSnapshot?
    @State private var undoDismiss: Task<Void, Never>?

    private let ticker = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var provider: AdhanPrayerTimes? {
        hasLocation ? AdhanPrayerTimes(latitude: latitude, longitude: longitude) : nil
    }

    var body: some View {
        let calendar = Calendar.app
        let today = DayKey(date: now, calendar: calendar)
        let entries = alarms.map { Entry(alarm: $0, shownAt: shownTime(of: $0, calendar: calendar), todayFire: todayFire(of: $0, today: today, calendar: calendar)) }
        let todayEntries = entries
            .filter { $0.alarm.isEnabled && $0.todayFire != nil }
            .sorted { ($0.todayFire ?? .distantFuture) < ($1.todayFire ?? .distantFuture) }
        let allEntries = nested(entries.sorted { sortKey($0.shownAt, calendar) < sortKey($1.shownAt, calendar) })
        let nestedIDs = Set(alarms.flatMap { AlarmActions.partAlarms(of: $0, alarms: alarms, tasks: tasks) }.map(\.id))
        let quiet = QuietSchedule(storedText: quietText)
        let needsLocation = !hasLocation && alarms.contains { $0.isEnabled && $0.time.isPrayerBased }

        CurvedPage(title: "التنبيهات", scrollable: false, onAdd: { editor = .new }) {
            List {
                if quiet.isQuiet(at: now, provider: provider, calendar: calendar) {
                    Section { QuietChip(now: now) }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                if notificationStatus == .denied, quiet.isInUse {
                    banner(
                        text: "إذن الإشعارات متوقف، فعدم الإزعاج ما يشتغل والمنبهات ترن عادي.",
                        button: "فتح إعدادات الجهاز"
                    ) { SystemSettings.open() }
                }
                if authStatus == .denied && alarms.contains(where: { $0.isEnabled && $0.delivery == .alarm }) {
                    banner(
                        text: "إذن المنبهات متوقف، فما راح ترن تنبيهاتك.",
                        button: "فتح إعدادات الجهاز"
                    ) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
                if notificationStatus == .denied && alarms.contains(where: { $0.isEnabled && $0.delivery == .notification }) {
                    banner(
                        text: "إذن الإشعارات متوقف، فما راح توصلك التنبيهات اللي نوعها إشعار فقط.",
                        button: "فتح إعدادات الجهاز"
                    ) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
                if needsLocation {
                    banner(
                        text: "عندك تنبيهات مرتبطة بالصلاة، لكن ما حددت موقعك.",
                        button: "تحديد الموقع"
                    ) { router.showSettings = true }
                }

                if alarms.isEmpty {
                    Section {
                        emptyState
                    }
                    .listRowBackground(Color.clear)
                } else {
                    if !todayEntries.isEmpty {
                        Section("اليوم") {
                            ForEach(todayEntries, id: \.alarm.id) { row($0) }
                        }
                        .listRowBackground(Theme.card)
                    }
                    Section("كل التنبيهات") {
                        ForEach(allEntries, id: \.alarm.id) { row($0, isNested: nestedIDs.contains($0.alarm.id)) }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.bottom, Metrics.homeRingDiameter / 2 + 8, for: .scrollContent)
        }
        .overlay(alignment: .bottom) {
            if let undoToken { undoToast(undoToken) }
        }
        .animation(.spring(duration: 0.3), value: undoToken != nil)
        .sheet(item: $editor) { target in
            AlarmEditorView(target: target)
                .appRoot()
        }
        .sheet(item: $taskSheet) { target in
            TaskEditorView(target: target)
                .appRoot()
        }
        .task(id: scenePhase) {
            authStatus = AlarmScheduler.authorizationState
            notificationStatus = await AlarmNotifier.authorizationStatus()
            AlarmActions.expireFinished(context: context)
        }
        .onReceive(ticker) { date in
            now = date
            authStatus = AlarmScheduler.authorizationState
            AlarmActions.expireFinished(context: context, now: date)
        }
    }

    // MARK: - Rows

    private struct Entry {
        let alarm: AlarmRecord
        /// The time shown large (a prayer alarm's time depends on the location). Nil = unknown.
        let shownAt: Date?
        /// When it rings today, if it does.
        let todayFire: Date?
    }

    /// Each alarm followed by the alarms of its small tasks.
    private func nested(_ entries: [Entry]) -> [Entry] {
        let byID = Dictionary(entries.map { ($0.alarm.id, $0) }, uniquingKeysWith: { first, _ in first })
        var children: [UUID: [Entry]] = [:]
        var inside = Set<UUID>()
        for entry in entries {
            let parts = AlarmActions.partAlarms(of: entry.alarm, alarms: alarms, tasks: tasks).compactMap { byID[$0.id] }
            guard !parts.isEmpty else { continue }
            children[entry.alarm.id] = parts
            inside.formUnion(parts.map(\.alarm.id))
        }
        return entries.filter { !inside.contains($0.alarm.id) }.flatMap { [$0] + (children[$0.alarm.id] ?? []) }
    }

    /// `isNested`: a small task's alarm shown under its big task's, whose switch controls it.
    private func row(_ entry: Entry, isNested: Bool = false) -> some View {
        let alarm = entry.alarm
        let timeText: String
        switch alarm.time {
        case let .clock(hour, minute):
            timeText = AlarmText.clockText(hour: hour, minute: minute, digits: digits)
        case .prayer:
            timeText = entry.shownAt.map { AlarmText.time($0, digits: digits) } ?? "—"
        }
        let detail = alarm.time.isPrayerBased
            ? AlarmText.summary(of: alarm.rule, digits: digits) + " · " + RepetitionText.summary(of: alarm.repetition, digits: digits) + AlarmText.endSuffix(of: alarm.rule, digits: digits)
            : RepetitionText.summary(of: alarm.repetition, digits: digits) + AlarmText.endSuffix(of: alarm.rule, digits: digits)

        return HStack(spacing: 8) {
            if isNested {
                Image(systemName: "arrow.turn.down.left")
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.leading, 12)
                    .accessibilityHidden(true)
            }
            Button { openAlarm(alarm) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(timeText)
                        .font(.system(size: isNested ? 26 : 38, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                    HStack(spacing: 6) {
                        Text(alarm.title)
                            .font(.subheadline.bold())
                            .foregroundStyle(Theme.textPrimary)
                        if alarm.linkedPageID != nil, !isNested {
                            Label("صفحة", systemImage: "square.grid.2x2")
                                .font(.caption2.bold())
                                .foregroundStyle(Theme.primaryStrong)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .overlay(Capsule().stroke(Theme.primaryStrong, lineWidth: 1))
                        }
                        if alarm.isMainTask {
                            Label("مهمة رئيسية", systemImage: "star.fill")
                                .font(.caption2.bold())
                                .foregroundStyle(Theme.primaryStrong)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .overlay(Capsule().stroke(Theme.primaryStrong, lineWidth: 1))
                        }
                        if alarm.delivery == .alarm, alarm.challenge != nil {
                            Label("تحدي", systemImage: "figure.walk")
                                .font(.caption2.bold())
                                .foregroundStyle(Theme.primaryStrong)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .overlay(Capsule().stroke(Theme.primaryStrong, lineWidth: 1))
                        }
                        if alarm.delivery == .alarm, alarm.stopDestination != nil {
                            Label("وجهة", systemImage: "arrow.up.forward.app")
                                .font(.caption2.bold())
                                .foregroundStyle(Theme.primaryStrong)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .overlay(Capsule().stroke(Theme.primaryStrong, lineWidth: 1))
                        }
                        if alarm.delivery == .notification {
                            Label("إشعار فقط", systemImage: "bell")
                                .font(.caption2.bold())
                                .foregroundStyle(Theme.primaryStrong)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .overlay(Capsule().stroke(Theme.primaryStrong, lineWidth: 1))
                        }
                    }
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    if alarm.time.isPrayerBased, alarm.isEnabled, let next = nextRing(of: alarm) {
                        Text(String(localized: "الرنة القادمة: ") + nextRingText(next))
                            .font(.caption)
                            .foregroundStyle(Theme.primaryStrong)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bounce)
            .accessibilityHint(Text("اضغط للتعديل"))

            if !isNested {
                Toggle(alarm.title, isOn: enabledBinding(alarm))
                    .labelsHidden()
            }
        }
        .opacity(alarm.isEnabled ? 1 : 0.45)
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing) {
            if alarm.linkedPageID == nil, alarm.partTaskID == nil {
            Button(role: .destructive) {
                showUndo(AlarmActions.delete(
                    alarm, tasks: tasks, completions: completions, context: context,
                    today: DayKey(date: Date(), calendar: Calendar.app, dayStartHour: dayStartHour)
                ))
            } label: {
                Label("حذف", systemImage: "trash")
            }
            }
            Button { openAlarm(alarm) } label: {
                Label("تعديل", systemImage: "pencil")
            }
            .tint(Theme.textSecondary)
        }
    }

    /// An alarm that belongs to a custom page opens the page (its schedule is edited there).
    private func openAlarm(_ alarm: AlarmRecord) {
        if let pageID = alarm.linkedPageID {
            router.openPageID = pageID
            router.selectedTab = .pages
        } else if let partID = alarm.partTaskID {
            guard let part = tasks.first(where: { $0.id == partID }),
                  let parent = tasks.first(where: { $0.id == part.parentID }) else { return }
            taskSheet = .edit(parent)
        } else {
            editor = .edit(alarm)
        }
    }

    private func enabledBinding(_ alarm: AlarmRecord) -> Binding<Bool> {
        Binding(
            get: { alarm.isEnabled },
            set: { newValue in
                AlarmActions.setEnabled(newValue, alarm: alarm, alarms: alarms, tasks: tasks, context: context)
                Task { @MainActor in await AlarmActions.requestAndReplan() }
            }
        )
    }

    private func banner(text: LocalizedStringKey, button: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(Theme.textPrimary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.gold)
                }
                Button(button, action: action)
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.primaryStrong)
                    .buttonStyle(.bounce)
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
        .listRowBackground(Theme.card)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "alarm")
                .font(.largeTitle)
                .foregroundStyle(Theme.primaryStrong)
                .accessibilityHidden(true)
            Text("ما عندك تنبيهات — أضف أول تنبيه")
                .font(.body)
                .foregroundStyle(Theme.textSecondary)
            Button("إضافة تنبيه") { editor = .new }
                .buttonStyle(.bouncePillProminent)
                .font(.headline)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    // MARK: - Times

    /// The time of day an alarm shows in the list (ignores which days it repeats on).
    private func shownTime(of alarm: AlarmRecord, calendar: Calendar) -> Date? {
        var rule = alarm.rule
        rule.repetition = .daily
        rule.endDay = nil
        return NotificationPlanner.dueTimes(of: rule, on: DayKey(date: now, calendar: calendar), provider: provider, calendar: calendar).first
    }

    private func todayFire(of alarm: AlarmRecord, today: DayKey, calendar: Calendar) -> Date? {
        NotificationPlanner.fireDate(of: alarm.rule, on: today, provider: provider, calendar: calendar)
    }

    /// The next moment this alarm will ring (prayer alarms move a little every day).
    private func nextRing(of alarm: AlarmRecord) -> Date? {
        NotificationPlanner.plan(alarms: [alarm.rule], from: now, limit: 1, provider: provider, calendar: Calendar.app).first?.fireDate
    }

    private func nextRingText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ar_SA")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = Calendar.app.timeZone
        formatter.dateFormat = "EEEE h:mm a"
        return digits.format(formatter.string(from: date))
    }

    private func sortKey(_ date: Date?, _ calendar: Calendar) -> Int {
        guard let date else { return Int.max }
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    // MARK: - Undo

    private func undoToast(_ token: DeletedAlarmSnapshot) -> some View {
        HStack(spacing: 12) {
            Text("تم حذف التنبيه")
                .font(.subheadline.bold())
                .foregroundStyle(Theme.textPrimary)
            Button("تراجع") {
                AlarmActions.undoDelete(token, context: context)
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

    private func showUndo(_ token: DeletedAlarmSnapshot) {
        undoToken = token
        AccessibilityNotification.Announcement(String(localized: "تم حذف التنبيه")).post()
        undoDismiss?.cancel()
        undoDismiss = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { undoToken = nil }
        }
    }
}
