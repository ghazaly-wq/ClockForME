import HabitCore
import SwiftUI

/// One task in the list: a check button, the title and its schedule summary.
/// State is never shown by color alone: done = filled check + strikethrough.
struct TaskRow: View {
    let title: String
    let subtitle: String
    let isDone: Bool
    var showsCheck = true
    /// Set for tasks that came from an alarm: its time, shown with an alarm icon.
    var alarmTime: String? = nil
    /// A small task shown under its big task: indented, smaller check, no schedule line.
    var isPart = false
    /// For a big task: how many of its small tasks are done ("٢ من ٣").
    var partsText: String? = nil
    /// The task's category, if any.
    var category: CategoryTag? = nil
    /// The tour points at this row's check.
    var isTourTarget = false
    let onToggle: () -> Void
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if showsCheck {
                Button(action: onToggle) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                        .font(isPart ? .title3 : .title2)
                        .foregroundStyle(isDone ? Theme.primaryStrong : Theme.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bounce)
                .tourTarget(isTourTarget ? .taskCheck : nil)
                .accessibilityLabel(Text(isDone ? "إلغاء الإكمال" : "إكمال المهمة"))
            }

            Button(action: onEdit) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(isPart ? .callout : .body)
                        .strikethrough(isDone)
                        .foregroundStyle(isDone ? Theme.textSecondary : Theme.textPrimary)
                    if isPart, let alarmTime {
                        // A small task made from one alarm time shows that time.
                        Label(alarmTime, systemImage: "alarm.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if !isPart {
                        HStack(spacing: 4) {
                            if let alarmTime {
                                Image(systemName: "alarm.fill")
                                    .font(.caption2)
                                    .accessibilityHidden(true)
                                Text(alarmTime + " · ")
                            }
                            if let partsText {
                                Image(systemName: "list.bullet.indent")
                                    .font(.caption2)
                                    .accessibilityHidden(true)
                                Text(partsText + " · ")
                            }
                            Text(subtitle)
                        }
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        if let category {
                            Label(category.name, systemImage: category.symbol)
                                .font(.caption.bold())
                                .foregroundStyle(category.color)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bounce)
            .accessibilityHint(Text("اضغط للتعديل"))
        }
        .padding(.vertical, isPart ? 0 : 2)
        .padding(.leading, isPart ? 28 : 0)
    }
}
