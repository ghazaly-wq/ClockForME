import HabitCore
import SwiftUI

/// The extra clock times of an alarm (inside the time section): one row per time with a remove button,
/// then "أضف وقت". The alarm rings at its main time and at each of these, every day it occurs.
struct ExtraClockTimesRows: View {
    @Binding var times: [ClockTime]
    /// The alarm's main time, used to suggest the next one (an hour after the last time).
    let mainTime: ClockTime
    var gate = Gate()

    var body: some View {
        ForEach(Array(times.indices), id: \.self) { index in
            HStack(spacing: 8) {
                DatePicker("وقت إضافي", selection: binding(index), displayedComponents: .hourAndMinute)
                Button {
                    remove(index)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.red)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bounce)
                .accessibilityLabel(Text("حذف الوقت"))
            }
        }
        if gate.isOpen(.severalTimes) {
            Button {
                add()
            } label: {
                Label("أضف وقت", systemImage: "plus.circle.fill")
                    .frame(minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.bounce)
            .foregroundStyle(Theme.primaryStrong)
        } else {
            LockedRow(feature: .severalTimes)
        }
    }

    // Bounds-checked so removing a row while SwiftUI still draws it can't crash.
    private func binding(_ index: Int) -> Binding<Date> {
        Binding(
            get: {
                guard index < times.count else { return Date() }
                let time = times[index]
                return Calendar.app.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                guard index < times.count else { return }
                let parts = Calendar.app.dateComponents([.hour, .minute], from: date)
                times[index] = ClockTime(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
            }
        )
    }

    private func remove(_ index: Int) {
        guard index < times.count else { return }
        times.remove(at: index)
    }

    private func add() {
        let last = times.last ?? mainTime
        times.append(ClockTime(hour: (last.hour + 1) % 24, minute: last.minute))
    }
}

/// "كل وقت مهمة صغيرة": for a main-task alarm with several times (prayers or clock times).
struct PartsSwitchSection: View {
    @Binding var isOn: Bool
    /// The alarm as it is being edited (the switch shows only when it rings at two times or more).
    let rule: AlarmRule
    /// The owner's choices for each time.
    @Binding var customs: [String: SlotCustom]

    var body: some View {
        if rule.slots.count > 1 {
            GatedSection(feature: .partsPerTime, inUse: isOn) { section }
                // Changing one clock time keeps what was chosen for it.
                .onChange(of: rule.slots) { old, new in customs = SlotCustom.moved(customs, from: old, to: new) }
        }
    }

    private var section: some View {
            Section {
                Toggle("كل وقت مهمة صغيرة", isOn: $isOn.animation())
                if isOn { SmallTaskRows(rule: rule, customs: $customs) }
            } footer: {
                Text(isOn
                     ? "كل صلاة (أو وقت) تصير مهمة صغيرة داخل المهمة. إذا خلّصت وحدة، ما يرن تنبيهها، والباقي يرن عادي. المهمة تخلص لما تخلص كلها. اضغط على أي وحدة عشان تخصصها."
                     : "مطفي: المهمة وحدة، وإذا خلّصتها ما يرن التنبيه في باقي الأوقات ذاك اليوم.")
            }
    }
}
