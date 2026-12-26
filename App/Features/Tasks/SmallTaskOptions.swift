import HabitCore
import SwiftUI

enum SmallTaskText {
    static func mode(_ mode: SlotCustom.Mode, typed: Bool) -> String {
        switch mode {
        case .inherit: return typed ? String(localized: "بدون تنبيه خاص") : String(localized: "مثل المهمة الكبيرة")
        case .alarm: return String(localized: "منبه")
        case .notification: return String(localized: "إشعار فقط")
        case .silent: return String(localized: "بدون تنبيه")
        }
    }

    /// "منبه · 5:30 م · تحدي": what was chosen, or that it follows the big task.
    static func summary(_ custom: SlotCustom, typed: Bool, digits: DigitStyle) -> String {
        var pieces = [mode(custom.mode, typed: typed)]
        if let time = custom.time, custom.mode != .silent, !(typed && custom.mode == .inherit) {
            pieces.append(AlarmText.summary(of: time, digits: digits))
        }
        if custom.mode == .alarm, custom.challenge != nil { pieces.append(String(localized: "تحدي")) }
        if custom.blocksApps, custom.hasOwnAlarm { pieces.append(String(localized: "قفل التطبيقات")) }
        return pieces.joined(separator: " · ")
    }
}

/// One row per time of the alarm ("كل وقت مهمة صغيرة"): opens the choices of that small task.
struct SmallTaskRows: View {
    let rule: AlarmRule
    @Binding var customs: [String: SlotCustom]
    var gate = Gate()
    @Environment(\.digitStyle) private var digits

    var body: some View {
        if !gate.isOpen(.smallTaskOptions), customs.isEmpty { LockedRow(feature: .smallTaskOptions) } else { rows }
    }

    private var rows: some View {
        ForEach(rule.slots, id: \.key) { slot in
            let custom = customs[slot.key] ?? SlotCustom()
            let name = AlarmActions.slotTitle(slot, rule: rule)
            NavigationLink {
                SmallTaskOptionsView(name: name, slotTime: rule.time(of: slot), custom: binding(slot.key))
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(custom.cleaned.title ?? name)
                    Text(SmallTaskText.summary(custom, typed: false, digits: digits))
                        .font(.caption)
                        .foregroundStyle(custom.isDefault ? Theme.textSecondary : Theme.primaryStrong)
                }
                .frame(minHeight: 44)
            }
        }
    }

    private func binding(_ key: String) -> Binding<SlotCustom> {
        Binding(get: { customs[key] ?? SlotCustom() }, set: { customs[key] = $0 == SlotCustom() ? nil : $0 })
    }
}

/// What one small task does differently from its big task.
struct SmallTaskOptionsView: View {
    let name: String
    /// The time the big task's alarm gives it; nil for a small task the owner typed.
    let slotTime: TimeSpec?
    @Binding var custom: SlotCustom
    var gate = Gate()
    @Environment(\.digitStyle) private var digits

    private var isTyped: Bool { slotTime == nil }

    private var mode: Binding<SlotCustom.Mode> {
        Binding(
            get: { custom.mode },
            set: { newMode in
                custom.mode = newMode
                // A typed small task has no time to fall back on.
                if isTyped, newMode != .inherit, custom.time == nil { custom.time = .currentClock() }
            }
        )
    }

    private var ownTime: Binding<Bool> {
        Binding(get: { custom.time != nil }, set: { custom.time = $0 ? slotTime : nil })
    }

    var body: some View {
        Form {
            if !isTyped {
                Section("الاسم") {
                    TextField(name, text: Binding(get: { custom.title ?? "" }, set: { custom.title = $0.isEmpty ? nil : $0 }))
                }
            }

            Section {
                Picker("طريقة التنبيه", selection: mode) {
                    ForEach(SlotCustom.Mode.allCases.filter { !(isTyped && $0 == .silent) }, id: \.self) {
                        Text(SmallTaskText.mode($0, typed: isTyped)).tag($0)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("طريقة التنبيه")
            } footer: {
                Text("الأيام تتبع المهمة الكبيرة.")
            }

            if custom.mode != .silent, !(isTyped && custom.mode == .inherit) {
                Section("الوقت") {
                    if let slotTime {
                        Toggle("وقت خاص", isOn: ownTime.animation())
                        if custom.time == nil {
                            Text(AlarmText.summary(of: slotTime, digits: digits)).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    if let time = custom.time {
                        TimeSpecPicker(time: Binding(get: { custom.time ?? time }, set: { custom.time = $0 }))
                    }
                }

                if custom.mode == .alarm {
                    ChallengeSection(challenge: $custom.challenge, destination: $custom.stopDestination, delivery: .alarm)
                }

                Section {
                    TextField(
                        "ملاحظة (اختياري)",
                        text: Binding(get: { custom.note ?? "" }, set: { custom.note = $0.isEmpty ? nil : $0 }), axis: .vertical
                    )
                    .lineLimit(1...3)
                    if custom.blocksApps || gate.isOpen(.appBlock) {
                        Toggle("اقفل التطبيقات لين أخلصها", isOn: $custom.blocksApps)
                    } else {
                        LockedRow(feature: .appBlock)
                    }
                } footer: {
                    Text("القفل يبدأ من وقت هذي المهمة الصغيرة. التفاصيل في الإعدادات ← قفل التطبيقات.")
                }
            }

            if !custom.isDefault {
                Section {
                    Button(isTyped ? "شيل التخصيص" : "رجّعها مثل المهمة الكبيرة") { custom = SlotCustom() }
                        .frame(minHeight: 44)
                }
            }
        }
        .navigationTitle(custom.cleaned.title ?? name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
