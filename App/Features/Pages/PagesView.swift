import HabitCore
import SwiftData
import SwiftUI

/// "صفحاتي": the list of the owner's custom pages. Opening one shows it in place (with a back button).
struct PagesView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.digitStyle) private var digits
    @Environment(AppRouter.self) private var router
    @AppStorage(SettingsKey.dayStartHour) private var dayStartHour = 0
    @Query(sort: [SortDescriptor(\PageRecord.sortOrder), SortDescriptor(\PageRecord.createdAt)])
    private var allRecords: [PageRecord]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var openID: UUID?
    @State private var lastOpenID: UUID?
    @State private var width: CGFloat = 393
    @State private var showNew = false
    var gate = Gate()

    private func addPage() {
        if gate.isOpen(.pages) { showNew = true } else { router.showLocked(.pages) }
    }

    private var pages: [PageRecord] { allRecords.filter { !$0.isTemplate } }
    private var isOpen: Bool { openID != nil }
    private var detailRecord: PageRecord? {
        guard let id = openID ?? lastOpenID else { return nil }
        return pages.first { $0.id == id }
    }

    var body: some View {
        // The list and the opened page sit side by side in plain screen coordinates (left-to-right, like the
        // tab pager). Opening slides the page in from the left (forward in this RTL app) while the list drifts
        // the other way and dims; closing reverses it. The shared header morphs by itself.
        ZStack {
            list
                .environment(\.headerEnabled, !isOpen)
                .environment(\.layoutDirection, .rightToLeft)
                .background(Theme.surface)
                .offset(x: isOpen ? (reduceMotion ? 0 : width * 0.28) : 0)
                .opacity(isOpen ? (reduceMotion ? 0 : 0.5) : 1)
                .allowsHitTesting(!isOpen)
                .accessibilityHidden(isOpen)
            if let record = detailRecord {
                PageDetailView(
                    record: record, onBack: { self.openID = nil }, onOpen: { self.openID = $0 },
                    onDelete: { self.deletePage(record.id, everything: $0) }
                )
                    .id(record.id)
                    .environment(\.headerEnabled, isOpen)
                    .environment(\.layoutDirection, .rightToLeft)
                    .background(Theme.surface)
                    .offset(x: isOpen ? 0 : (reduceMotion ? 0 : -width))
                    .opacity(isOpen || !reduceMotion ? 1 : 0)
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(!isOpen)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max($0, 1) }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.38), value: openID)
        .onChange(of: openID) { _, new in
            if let new {
                lastOpenID = new
            } else {
                // Keep the page alive until its slide-out has finished.
                let closing = lastOpenID
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(0.5))
                    if openID == nil, lastOpenID == closing { lastOpenID = nil }
                }
            }
        }
        // Alarms, tasks and links can ask to open a page.
        .onChange(of: router.openPageID, initial: true) { _, newValue in
            if let newValue {
                openID = newValue
                router.openPageID = nil
            }
        }
        .sheet(isPresented: $showNew) {
            NewPageSheet { id in
                openID = id
            }
            .appRoot()
        }
    }

    /// Slides the page out, takes it off the screen, then deletes it.
    private func deletePage(_ id: UUID, everything: Bool) {
        if openID == id { openID = nil }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.55))
            if openID == nil { lastOpenID = nil }
            // The page saves its session when it disappears; let that finish before removing the sessions.
            try? await Task.sleep(for: .milliseconds(100))
            PageActions.delete(
                pageID: id, everything: everything, context: context,
                today: DayKey(date: Date(), calendar: Calendar.app, dayStartHour: dayStartHour)
            )
        }
    }

    // MARK: - List

    private var list: some View {
        CurvedPage(title: "صفحاتي", onAdd: addPage) {
            if pages.isEmpty {
                emptyState
            } else {
                VStack(spacing: 12) {
                    ForEach(pages) { record in
                        pageCard(record.definition)
                    }
                }
            }
        }
    }

    private func pageCard(_ page: PageDefinition) -> some View {
        let calendar = Calendar.app
        let today = DayKey(date: Date(), calendar: calendar, dayStartHour: dayStartHour)
        let accent = PageAccent(name: page.accent).color
        var lines: [String] = []
        if let schedule = page.schedule {
            lines.append(RepetitionText.summary(of: schedule.repetition, digits: digits) + " · " + AlarmText.summary(of: AlarmRule(title: "", repetition: schedule.repetition, time: schedule.time, extraPrayers: schedule.extraPrayers, endDay: schedule.endDay, extraClockTimes: schedule.time.isPrayerBased ? [] : schedule.extraClockTimes), digits: digits) + AlarmText.endSuffix(of: AlarmRule(title: "", repetition: schedule.repetition, time: schedule.time, endDay: schedule.endDay), digits: digits))
        } else {
            lines.append("بدون موعد")
        }
        if page.rotatesTabs, let tab = PageLogic.tab(for: today, page: page, calendar: calendar) {
            lines.append("جلسة اليوم: " + tab.name)
        } else if page.tabs.count > 1 {
            lines.append(digits.format("\(page.tabs.count) تبويبات"))
        }
        let isToday = PageLogic.isScheduled(page, on: today, calendar: calendar)

        return Button { openID = page.id } label: {
            HStack(spacing: 14) {
                Text(page.emoji)
                    .font(.system(size: 30))
                    .frame(width: 56, height: 56)
                    .background(accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(page.name)
                            .font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                        if isToday {
                            Label("اليوم", systemImage: "calendar")
                                .font(.caption2.bold())
                                .foregroundStyle(Theme.primaryStrong)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .overlay(Capsule().stroke(Theme.primaryStrong, lineWidth: 1))
                        }
                        if page.isMainTask {
                            Label("مهمة رئيسية", systemImage: "star.fill")
                                .font(.caption2.bold())
                                .foregroundStyle(Theme.primaryStrong)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .overlay(Capsule().stroke(Theme.primaryStrong, lineWidth: 1))
                        }
                    }
                    ForEach(lines, id: \.self) { line in
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(minHeight: 44)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 4).padding(.vertical, 14)
            }
        }
        .buttonStyle(.bounce)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.grid.2x2")
                .font(.largeTitle)
                .foregroundStyle(Theme.primaryStrong)
                .accessibilityHidden(true)
            Text("ما عندك صفحات")
                .font(.title3.bold())
                .foregroundStyle(Theme.textPrimary)
            Text("ابنِ صفحتك الخاصة (تمارين، قراءة، ماء...) من قطع تركبها بنفسك، وسجّل فيها كل يوم.")
                .font(.body)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button { addPage() } label: {
                Label("إضافة صفحة", systemImage: "plus")
                    .font(.headline)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.bouncePillProminent)
            .gated(.pages)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }
}

/// New page: blank, a built-in template, or one of his saved templates.
struct NewPageSheet: View {
    let onCreate: (UUID) -> Void
    var gate = Gate()

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage(SettingsKey.dayStartHour) private var dayStartHour = 0
    @Query(sort: \PageRecord.createdAt) private var allRecords: [PageRecord]

    private var today: DayKey {
        DayKey(date: Date(), calendar: Calendar.app, dayStartHour: dayStartHour)
    }

    private func create(_ definition: PageDefinition) {
        let record = PageActions.create(definition, in: context, existing: allRecords.filter { !$0.isTemplate }, today: today)
        dismiss()
        onCreate(record.id)
    }

    var body: some View {
        NavigationStack {
            List {
                GatedSection(feature: .ai) {
                Section {
                    NavigationLink {
                        AIPageBuilderView { definition in create(definition) }
                    } label: {
                        Label("ابنِ صفحة بالذكاء الاصطناعي", systemImage: "sparkles")
                            .foregroundStyle(Theme.textPrimary)
                            .frame(minHeight: 44, alignment: .leading)
                    }
                }
                }
                GatedSection(feature: .pageEditing) {
                Section {
                    Button { create(PageTemplates.blank()) } label: {
                        Label("صفحة فارغة", systemImage: "square.dashed")
                            .foregroundStyle(Theme.textPrimary)
                            .frame(minHeight: 44, alignment: .leading)
                    }
                }
                }
                Section("قوالب جاهزة") {
                    ForEach(PageTemplates.all) { info in
                        Button {
                            if let page = PageTemplates.make(info.id) { create(page) }
                        } label: {
                            templateRow(emoji: info.emoji, name: info.name, summary: info.summary)
                        }
                    }
                }
                let mine = allRecords.filter { $0.isTemplate }
                if !mine.isEmpty {
                    Section("قوالبي") {
                        ForEach(mine) { record in
                            let page = record.definition
                            Button {
                                create(PageActions.instantiate(page))
                            } label: {
                                templateRow(emoji: page.emoji, name: page.name, summary: "قالب محفوظ")
                            }
                        }
                        .onDelete { offsets in
                            for index in offsets { context.delete(mine[index]) }
                            try? context.save()
                        }
                    }
                }
            }
            .navigationTitle("صفحة جديدة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func templateRow(emoji: String, name: String, summary: String) -> some View {
        HStack(spacing: 12) {
            Text(emoji).font(.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline).foregroundStyle(Theme.textPrimary)
                Text(summary).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44)
    }
}
