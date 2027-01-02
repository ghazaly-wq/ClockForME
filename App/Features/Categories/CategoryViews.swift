import HabitCore
import SwiftData
import SwiftUI

/// How a category looks in lists: always its symbol and name, never its color alone.
struct CategoryTag: Equatable {
    let name: String
    let symbol: String
    let color: Color

    init(_ record: CategoryRecord) {
        name = record.name
        symbol = record.symbol
        color = PageAccent(name: record.colorName).color
    }
}

/// The "التصنيف" section of an editor: pick a category, or make a new one that is chosen right away.
struct CategorySection: View {
    @Binding var categoryID: UUID?
    @Query(sort: [SortDescriptor(\CategoryRecord.sortOrder), SortDescriptor(\CategoryRecord.createdAt)])
    private var categories: [CategoryRecord]
    @State private var showNew = false

    /// A deleted category shows as "none".
    private var selection: Binding<UUID?> {
        Binding(
            get: { categoryID.flatMap { id in categories.contains { $0.id == id } ? id : nil } },
            set: { categoryID = $0 }
        )
    }

    var body: some View {
        Section("التصنيف") {
            Picker("التصنيف", selection: selection) {
                Text("بدون").tag(UUID?.none)
                ForEach(categories) { category in
                    Label(category.name, systemImage: category.symbol).tag(UUID?.some(category.id))
                }
            }
            Button { showNew = true } label: {
                Label("تصنيف جديد", systemImage: "plus.circle.fill")
                    // The whole row takes the tap, not only the words.
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.bounce)
            .foregroundStyle(Theme.primaryStrong)
            .sheet(isPresented: $showNew) {
                CategoryEditorView(category: nil) { categoryID = $0 }
                    .appRoot()
            }
        }
    }
}

/// Creates a category, or edits one. `onSaved` gets its id.
struct CategoryEditorView: View {
    let category: CategoryRecord?
    var onSaved: (UUID) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var categories: [CategoryRecord]
    @State private var name: String
    @State private var symbol: String
    @State private var colorName: String

    private static let symbols = [
        "tag.fill", "moon.stars.fill", "book.closed.fill", "figure.run", "dumbbell.fill", "graduationcap.fill",
        "book.fill", "pencil.and.ruler.fill", "briefcase.fill", "laptopcomputer", "heart.fill", "fork.knife",
        "drop.fill", "bed.double.fill", "house.fill", "cart.fill", "person.2.fill", "phone.fill",
        "car.fill", "dollarsign.circle.fill", "paintbrush.fill", "gamecontroller.fill", "leaf.fill", "star.fill"
    ]

    private struct Suggestion: Identifiable {
        let name: String
        let symbol: String
        let color: PageAccent
        var id: String { name }
    }

    private static let suggestions = [
        Suggestion(name: "دينية", symbol: "moon.stars.fill", color: .green),
        Suggestion(name: "رياضية", symbol: "figure.run", color: .orange),
        Suggestion(name: "دراسية", symbol: "graduationcap.fill", color: .blue),
        Suggestion(name: "صحة", symbol: "heart.fill", color: .pink),
        Suggestion(name: "عمل", symbol: "briefcase.fill", color: .purple),
        Suggestion(name: "بيت", symbol: "house.fill", color: .gray)
    ]

    init(category: CategoryRecord?, onSaved: @escaping (UUID) -> Void = { _ in }) {
        self.category = category
        self.onSaved = onSaved
        _name = State(initialValue: category?.name ?? "")
        _symbol = State(initialValue: category?.symbol ?? "tag.fill")
        _colorName = State(initialValue: category?.colorName ?? PageAccent.green.rawValue)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var isDuplicate: Bool {
        categories.contains { $0.id != category?.id && $0.name == trimmed }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("اسم التصنيف", text: $name)
                    let open = Self.suggestions.filter { item in !categories.contains { $0.name == item.name } }
                    if category == nil, !open.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                            ForEach(open) { item in
                                ChoiceChip(label: item.name, isSelected: trimmed == item.name) {
                                    name = item.name
                                    symbol = item.symbol
                                    colorName = item.color.rawValue
                                }
                            }
                        }
                    }
                } footer: {
                    if isDuplicate { Text("عندك تصنيف بنفس الاسم.").foregroundStyle(Theme.danger) }
                }

                Section("الرمز") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                        ForEach(Self.symbols, id: \.self) { item in
                            Button { symbol = item } label: {
                                Image(systemName: item)
                                    .font(.title3)
                                    .foregroundStyle(symbol == item ? Color.white : Theme.textPrimary)
                                    .frame(width: 44, height: 44)
                                    .background(
                                        symbol == item ? PageAccent(name: colorName).color : Theme.surface,
                                        in: RoundedRectangle(cornerRadius: 12)
                                    )
                            }
                            .buttonStyle(.bounce)
                            .accessibilityAddTraits(symbol == item ? .isSelected : [])
                        }
                    }
                }

                Section("اللون") {
                    HStack(spacing: 0) {
                        ForEach(PageAccent.allCases) { accent in
                            Button { colorName = accent.rawValue } label: {
                                ZStack {
                                    Circle().fill(accent.color).frame(width: 30, height: 30)
                                    if colorName == accent.rawValue {
                                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.bounce)
                            .accessibilityLabel(Text(accent.arabicName))
                            .accessibilityAddTraits(colorName == accent.rawValue ? .isSelected : [])
                        }
                    }
                }
            }
            .navigationTitle(category == nil ? "تصنيف جديد" : "تعديل التصنيف")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") { save() }.disabled(trimmed.isEmpty || isDuplicate)
                }
            }
        }
    }

    private func save() {
        if let category {
            category.name = trimmed
            category.symbol = symbol
            category.colorName = colorName
            try? context.save()
            onSaved(category.id)
        } else {
            onSaved(CategoryActions.create(name: trimmed, symbol: symbol, colorName: colorName, existing: categories, context: context).id)
        }
        dismiss()
    }
}

/// "تصفية": choose which category the Tasks page shows; categories are also edited, reordered and deleted here.
struct CategoryFilterSheet: View {
    @Binding var filter: CategoryFilter
    let tasks: [TaskRecord]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.digitStyle) private var digits
    @Query(sort: [SortDescriptor(\CategoryRecord.sortOrder), SortDescriptor(\CategoryRecord.createdAt)])
    private var categories: [CategoryRecord]
    @State private var showNew = false
    @State private var editing: CategoryRecord?
    @State private var deleting: CategoryRecord?

    private func count(_ id: UUID) -> Int {
        tasks.topLevel.filter { $0.categoryID == id && $0.endDay == nil }.count
    }

    private func choose(_ value: CategoryFilter) {
        filter = value
        dismiss()
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    choice("كل المهمات", symbol: "tray.full.fill", color: Theme.primaryStrong, isOn: filter == .all) { choose(.all) }
                    choice("بدون تصنيف", symbol: "tag.slash.fill", color: Theme.textSecondary, isOn: filter == .uncategorized) { choose(.uncategorized) }
                }
                Section {
                    ForEach(categories) { category in
                        choice(
                            LocalizedStringKey(category.name), symbol: category.symbol,
                            color: PageAccent(name: category.colorName).color,
                            detail: digits.format(count(category.id)), isOn: filter == .only(category.id)
                        ) { choose(.only(category.id)) }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { deleting = category } label: { Label("حذف", systemImage: "trash") }
                            Button { editing = category } label: { Label("تعديل", systemImage: "pencil") }
                                .tint(Theme.textSecondary)
                        }
                        .contextMenu {
                            Button { editing = category } label: { Label("تعديل", systemImage: "pencil") }
                            Button(role: .destructive) { deleting = category } label: { Label("حذف", systemImage: "trash") }
                        }
                    }
                    .onMove { CategoryActions.move(categories, from: $0, to: $1, context: context) }
                    Button { showNew = true } label: {
                        Label("تصنيف جديد", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bounce)
                    .foregroundStyle(Theme.primaryStrong)
                } header: {
                    Text("تصنيفاتي")
                } footer: {
                    Text(categories.isEmpty
                         ? "سوّ تصنيف، وبعدها اختره من محرر أي مهمة."
                         : "اسحب التصنيف لليسار عشان تعدله أو تحذفه، واضغط عليه مطوّل واسحبه عشان ترتبه.")
                }
            }
            .navigationTitle("تصفية المهمات")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
            .sheet(isPresented: $showNew) { CategoryEditorView(category: nil).appRoot() }
            .sheet(item: $editing) { CategoryEditorView(category: $0).appRoot() }
            .confirmationDialog(
                "حذف \"\(deleting?.name ?? "")\"", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible, presenting: deleting
            ) { category in
                Button("حذف التصنيف", role: .destructive) {
                    if filter == .only(category.id) { filter = .all }
                    CategoryActions.delete(category, tasks: tasks, context: context)
                }
                Button("إلغاء", role: .cancel) {}
            } message: { category in
                Text(digits.format(String(localized: "فيه \(count(category.id)) مهمات. المهمات تبقى، بس تصير بدون تصنيف.")))
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func choice(
        _ title: LocalizedStringKey, symbol: String, color: Color, detail: String? = nil, isOn: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(color).frame(width: 28)
                Text(title).foregroundStyle(Theme.textPrimary)
                Spacer()
                if let detail { Text(detail).foregroundStyle(Theme.textSecondary) }
                if isOn { Image(systemName: "checkmark").foregroundStyle(Theme.primaryStrong) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bounce)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
