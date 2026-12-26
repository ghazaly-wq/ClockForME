import HabitCore
import SwiftUI
import UIKit
import UserNotifications

/// Reads and writes the "do not disturb" setting.
enum QuietSettings {
    static func load() -> QuietSchedule {
        QuietSchedule(storedText: UserDefaults.standard.string(forKey: SettingsKey.quietSchedule) ?? "")
    }
}

/// The "عدم الإزعاج" section of Settings: the switch, and a link to the automatic times.
struct QuietSettingsSection: View {
    @AppStorage(SettingsKey.quietSchedule) private var text = ""
    @Environment(\.digitStyle) private var digits
    @State private var showDenied = false

    private var schedule: QuietSchedule { QuietSchedule(storedText: text) }

    var body: some View {
        GatedSection(feature: .quietHours, inUse: schedule.isInUse) { section }
    }

    private var section: some View {
        Section {
            Toggle("عدم الإزعاج", isOn: Binding(get: { schedule.manualOn }, set: { setManual($0) }))
            NavigationLink { QuietWindowsView() } label: {
                LabeledContent("أوقات تلقائية") {
                    let count = schedule.windows.filter(\.isEnabled).count
                    Text(count == 0 ? String(localized: "ما فيه") : digits.format(count))
                }
            }
        } header: {
            Text("عدم الإزعاج")
        } footer: {
            Text("وهو مفعّل، كل منبه يجيك إشعار عادي بدون رنين. لما تطفيه يرجع كل شي مثل ما كان، وتنبيهاتك ما تتغير. إذا كان عندك منبه مؤجّل من قبل، يرن مرة وحدة.")
        }
        .alert("فعّل إذن الإشعارات أول", isPresented: $showDenied) {
            Button("فتح إعدادات الجهاز") { SystemSettings.open() }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("عدم الإزعاج يحوّل المنبهات لإشعارات. بدون الإذن ما راح يوصلك شي، فخلّيناها ترن.")
        }
    }

    private func setManual(_ on: Bool) {
        var value = schedule
        value.manualOn = on
        text = value.storedText
        guard on else { return }
        Task { @MainActor in
            if await !AlarmNotifier.requestAuthorizationIfNeeded() {
                var refused = QuietSchedule(storedText: text)
                refused.manualOn = false
                text = refused.storedText
                showDenied = true
            } else {
                // The permission may have been given just now, after the first re-plan already ran.
                await AlarmActions.replan(container: AppEnvironment.shared.container)
            }
        }
    }
}

enum SystemSettings {
    @MainActor
    static func open() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

/// The windows that turn "do not disturb" on by themselves.
struct QuietWindowsView: View {
    @AppStorage(SettingsKey.quietSchedule) private var text = ""
    @AppStorage(SettingsKey.hasPrayerLocation) private var hasLocation = false
    @Environment(\.digitStyle) private var digits
    @State private var editing: QuietWindow?
    @State private var denied = false

    private var schedule: QuietSchedule { QuietSchedule(storedText: text) }

    private func change(_ body: (inout QuietSchedule) -> Void) {
        var value = schedule
        body(&value)
        text = value.storedText
    }

    var body: some View {
        List {
            if denied {
                Section {
                    Text("إذن الإشعارات متوقف، فالأوقات ما تشتغل والمنبهات ترن عادي.")
                    Button("فتح إعدادات الجهاز") { SystemSettings.open() }
                        .buttonStyle(.bounce)
                        .foregroundStyle(Theme.primaryStrong)
                }
            }
            if !hasLocation, schedule.windows.contains(where: { $0.isEnabled && $0.isPrayerBased }) {
                Section {
                    NavigationLink { PrayerSettingsView() } label: {
                        Label("حدد موقعك عشان تشتغل الأوقات المرتبطة بالصلاة", systemImage: "location.slash")
                    }
                }
            }
            Section {
                ForEach(schedule.windows) { window in
                    HStack(spacing: 8) {
                        Button { editing = window } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(window.name.isEmpty ? String(localized: "وقت هدوء") : window.name)
                                    .font(.headline)
                                    .foregroundStyle(Theme.textPrimary)
                                Text(QuietText.span(window, digits: digits))
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textSecondary)
                                Text(QuietText.days(window))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.bounce)
                        Toggle(window.name, isOn: Binding(
                            get: { window.isEnabled },
                            set: { on in change { s in
                                if let i = s.windows.firstIndex(where: { $0.id == window.id }) { s.windows[i].isEnabled = on }
                            } }
                        ))
                        .labelsHidden()
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            change { $0.windows.removeAll { $0.id == window.id } }
                        } label: { Label("حذف", systemImage: "trash") }
                    }
                }
                Button {
                    editing = QuietWindow(start: .clock(hour: 23, minute: 0), end: .clock(hour: 6, minute: 0))
                } label: {
                    Label("أضف وقت", systemImage: "plus.circle.fill").frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.bounce)
                .foregroundStyle(Theme.primaryStrong)
            } footer: {
                Text("في هذي الأوقات يتفعّل عدم الإزعاج لحاله ويطفى لحاله، حتى لو التطبيق مسكّر. وتقدر تربط البداية أو النهاية بصلاة، ويتغير الوقت معها كل يوم.")
            }
        }
        .navigationTitle("أوقات عدم الإزعاج")
        .navigationBarTitleDisplayMode(.inline)
        .task { denied = await AlarmNotifier.authorizationStatus() == .denied }
        .sheet(item: $editing) { window in
            QuietWindowEditor(window: window, isNew: !schedule.windows.contains { $0.id == window.id }) { saved in
                change { s in
                    if let i = s.windows.firstIndex(where: { $0.id == saved.id }) { s.windows[i] = saved } else { s.windows.append(saved) }
                }
                Task { @MainActor in
                    denied = await !AlarmNotifier.requestAuthorizationIfNeeded()
                    await AlarmActions.replan(container: AppEnvironment.shared.container)
                }
            }
            .appRoot()
        }
    }
}

enum QuietText {
    static func span(_ window: QuietWindow, digits: DigitStyle) -> String {
        String(localized: "من \(AlarmText.summary(of: window.start, digits: digits)) إلى \(AlarmText.summary(of: window.end, digits: digits))")
    }

    static func days(_ window: QuietWindow) -> String {
        if window.weekdays.count == Weekday.allCases.count { return String(localized: "كل يوم") }
        return Weekday.allCases.filter { window.weekdays.contains($0) }.map { RepetitionText.name(of: $0) }.joined(separator: "، ")
    }
}

private struct QuietWindowEditor: View {
    @State var window: QuietWindow
    let isNew: Bool
    let onSave: (QuietWindow) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("الاسم") { TextField("مثلاً: النوم، الدوام", text: $window.name) }
                Section("من") { TimeSpecPicker(time: $window.start) }
                Section {
                    TimeSpecPicker(time: $window.end)
                } header: {
                    Text("إلى")
                } footer: {
                    Text("إذا كانت النهاية قبل البداية، ينتهي الوقت في اليوم اللي بعده.")
                }
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                        ForEach(Weekday.allCases, id: \.self) { day in
                            ChoiceChip(label: RepetitionText.name(of: day), isSelected: window.weekdays.contains(day)) {
                                if window.weekdays.contains(day) {
                                    if window.weekdays.count > 1 { window.weekdays.remove(day) }
                                } else {
                                    window.weekdays.insert(day)
                                }
                            }
                        }
                    }
                } header: {
                    Text("الأيام اللي يبدأ فيها")
                }
            }
            .navigationTitle(isNew ? "وقت جديد" : "تعديل الوقت")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") {
                        window.name = window.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(window)
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Picks one time: a clock time, or before/after a prayer.
struct TimeSpecPicker: View {
    @Binding var time: TimeSpec
    @Environment(\.digitStyle) private var digits

    var body: some View {
        Picker("نوع الوقت", selection: Binding(
            get: { time.isPrayerBased },
            set: { time = $0 ? .prayer(.isha, .after, hours: 0, minutes: 0) : .clock(hour: 7, minute: 0) }
        )) {
            Text("ساعة محددة").tag(false)
            Text("مرتبط بصلاة").tag(true)
        }
        .pickerStyle(.segmented)

        switch time {
        case let .clock(hour, minute):
            DatePicker("الوقت", selection: Binding(
                get: { Calendar.app.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date() },
                set: { date in
                    let parts = Calendar.app.dateComponents([.hour, .minute], from: date)
                    time = .clock(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
                }
            ), displayedComponents: .hourAndMinute)
        case let .prayer(prayer, direction, hours, minutes):
            Picker("الصلاة", selection: Binding(
                get: { prayer }, set: { time = .prayer($0, direction, hours: hours, minutes: minutes) }
            )) {
                ForEach(Prayer.allCases, id: \.self) { Text(AlarmText.name(of: $0)).tag($0) }
            }
            Picker("متى", selection: Binding(
                get: { direction }, set: { time = .prayer(prayer, $0, hours: hours, minutes: minutes) }
            )) {
                Text("قبل").tag(Direction.before)
                Text("بعد").tag(Direction.after)
            }
            .pickerStyle(.segmented)
            Picker("الساعات", selection: Binding(
                get: { hours }, set: { time = .prayer(prayer, direction, hours: $0, minutes: minutes) }
            )) {
                ForEach(0...12, id: \.self) { Text(digits.format($0)).tag($0) }
            }
            Picker("الدقائق", selection: Binding(
                get: { minutes }, set: { time = .prayer(prayer, direction, hours: hours, minutes: $0) }
            )) {
                ForEach(0...59, id: \.self) { Text(digits.format($0)).tag($0) }
            }
            Text(AlarmText.summary(of: time, digits: digits))
                .font(.callout.bold())
                .foregroundStyle(Theme.primaryStrong)
        }
    }
}

/// Shown on Home and Alarms while "do not disturb" is on; tapping it opens Settings.
struct QuietChip: View {
    let now: Date
    @Environment(AppRouter.self) private var router
    @AppStorage(SettingsKey.quietSchedule) private var text = ""
    @AppStorage(SettingsKey.hasPrayerLocation) private var hasLocation = false
    @AppStorage(SettingsKey.prayerLatitude) private var latitude = 0.0
    @AppStorage(SettingsKey.prayerLongitude) private var longitude = 0.0

    private var label: String? {
        let schedule = QuietSchedule(storedText: text)
        if schedule.manualOn { return String(localized: "عدم الإزعاج مفعّل") }
        let provider = hasLocation ? AdhanPrayerTimes(latitude: latitude, longitude: longitude) : nil
        guard let window = schedule.activeWindow(at: now, provider: provider, calendar: Calendar.app) else { return nil }
        return window.name.isEmpty
            ? String(localized: "عدم الإزعاج مفعّل الحين")
            : String(localized: "عدم الإزعاج مفعّل: \(window.name)")
    }

    var body: some View {
        if let label {
            Button { router.showSettings = true } label: {
                Label(label, systemImage: "moon.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.primaryStrong)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Theme.primaryStrong.opacity(0.15), in: Capsule())
            }
            .buttonStyle(.bounce)
            .accessibilityHint(Text("يفتح الإعدادات"))
        }
    }
}
