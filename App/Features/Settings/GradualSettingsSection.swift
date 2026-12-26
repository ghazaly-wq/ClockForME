import HabitCore
import SwiftData
import SwiftUI

/// "البدء بالتدريج" in Settings: its switch, and the list of what each level opens.
struct GradualSettingsSection: View {
    var gate = Gate()
    @Environment(\.modelContext) private var context
    @Environment(\.digitStyle) private var digits
    @State private var level: Int?

    private var isPastTheEnd: Bool { (level ?? 1) >= GradualAccess.finalLevel }

    var body: some View {
        Section {
            Toggle("البدء بالتدريج", isOn: Binding(
                get: { gate.access.isOn },
                set: { on in
                    var access = gate.access
                    if on { access.start(level: GradualLevel.current(context: context)) } else { access.stop() }
                    GradualStore.save(access)
                }
            ))
            .disabled(isPastTheEnd && !gate.access.isOn)
            NavigationLink("وش ينفتح في كل مستوى") { GradualView() }
        } header: {
            Text("البدء بالتدريج")
        } footer: {
            Text(isPastTheEnd
                 ? digits.format(String(localized: "وصلت المستوى \(GradualAccess.finalLevel) أو أكثر، فكل شي مفتوح لك."))
                 : String(localized: "يخلي الأساسيات بس مفتوحة، والباقي ينفتح كل ما ارتفع مستواك. اللي عندك من قبل يبقى شغال."))
        }
        .task { level = GradualLevel.current(context: context) }
    }
}

@MainActor
enum GradualLevel {
    static func current(context: ModelContext) -> Int {
        ProgressSnapshot.make(
            tasks: (try? context.fetch(FetchDescriptor<TaskRecord>())) ?? [],
            completions: (try? context.fetch(FetchDescriptor<CompletionRecord>())) ?? [],
            now: Date(), dayStartHour: UserDefaults.standard.integer(forKey: SettingsKey.dayStartHour),
            extras: ProgressExtras.load(context: context)
        ).summary.level
    }
}
