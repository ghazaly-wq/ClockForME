import HabitCore
import SwiftUI

/// "البدء بالتدريج" as stored in the settings.
enum GradualStore {
    static func load() -> GradualAccess {
        let defaults = UserDefaults.standard
        return GradualAccess(
            isOn: defaults.bool(forKey: SettingsKey.gradualModeOn),
            highestLevel: defaults.integer(forKey: SettingsKey.gradualHighestLevel)
        )
    }

    static func save(_ access: GradualAccess) {
        UserDefaults.standard.set(access.isOn, forKey: SettingsKey.gradualModeOn)
        UserDefaults.standard.set(access.highestLevel, forKey: SettingsKey.gradualHighestLevel)
    }

    @discardableResult
    static func reach(level: Int) -> GradualAccess.Change {
        var access = load()
        let change = access.reach(level: level)
        if change != GradualAccess.Change() { save(access) }
        return change
    }
}

/// What a view needs to lock its parts. A stored property of the view, so it redraws when the mode changes.
struct Gate: DynamicProperty {
    @AppStorage(SettingsKey.gradualModeOn) private var isOn = false
    @AppStorage(SettingsKey.gradualHighestLevel) private var highestLevel = 1

    var access: GradualAccess { GradualAccess(isOn: isOn, highestLevel: highestLevel) }

    func isOpen(_ feature: AppFeature) -> Bool { access.isOpen(feature) }

    /// A label for a segmented control, whose segments can't be dimmed one by one.
    func label(_ title: String, _ feature: AppFeature) -> String { isOpen(feature) ? title : "🔒 " + title }

    /// A selection that refuses the locked values and says why.
    func guarded<Value: Equatable>(
        _ selection: Binding<Value>, router: AppRouter, _ feature: @escaping (Value) -> AppFeature?
    ) -> Binding<Value> {
        Binding(
            get: { selection.wrappedValue },
            set: { value in
                if value != selection.wrappedValue, let locked = feature(value), !isOpen(locked) {
                    router.showLocked(locked)
                } else {
                    selection.wrappedValue = value
                }
            }
        )
    }
}

private struct GatedModifier: ViewModifier {
    let feature: AppFeature
    var gate = Gate()
    @Environment(AppRouter.self) private var router
    @Environment(\.digitStyle) private var digits

    func body(content: Content) -> some View {
        let locked = !gate.isOpen(feature)
        content
            .opacity(locked ? 0.4 : 1)
            .allowsHitTesting(!locked)
            .accessibilityHidden(locked)
            .overlay {
                if locked {
                    Button { router.showLocked(feature) } label: {
                        Color.clear
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "lock.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(Theme.textSecondary)
                                    .padding(4)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(LockedText.voiceOver(feature, digits: digits)))
                }
            }
    }
}

extension View {
    /// Dims and locks a view while "gradual start" hasn't opened its feature; tapping it says which level does.
    func gated(_ feature: AppFeature) -> some View { modifier(GatedModifier(feature: feature)) }
}

enum LockedText {
    static func message(_ feature: AppFeature, digits: DigitStyle) -> String {
        digits.format(String(localized: "بسبب وضع التدريج: يجب الوصول للمستوى \(feature.unlockLevel) لفتح هذا الخيار"))
    }

    static func voiceOver(_ feature: AppFeature, digits: DigitStyle) -> String {
        digits.format(String(localized: "\(feature.arabicName)، مقفل حتى المستوى \(feature.unlockLevel)"))
    }
}

/// A Form section that shows one locked row while its feature isn't open. `inUse`: the owner already uses it, so it
/// stays as it is (existing things are never locked).
struct GatedSection<Content: View>: View {
    let feature: AppFeature
    var inUse = false
    var gate = Gate()
    @ViewBuilder let content: () -> Content

    var body: some View {
        if inUse || gate.isOpen(feature) {
            content()
        } else {
            Section { LockedRow(feature: feature) }
        }
    }
}

/// The dimmed row that stands for something locked.
struct LockedRow: View {
    let feature: AppFeature
    @Environment(AppRouter.self) private var router
    @Environment(\.digitStyle) private var digits

    var body: some View {
        Button { router.showLocked(feature) } label: {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill")
                Text(feature.arabicName)
                Spacer()
                Text(digits.format(String(localized: "مستوى \(feature.unlockLevel)"))).font(.caption)
            }
            .foregroundStyle(Theme.textSecondary)
            .opacity(0.6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bounce)
        .accessibilityLabel(Text(LockedText.voiceOver(feature, digits: digits)))
    }
}

/// The small "وضع التدريج: مفعّل" under the settings button.
struct GradualBadge: View {
    var gate = Gate()
    @Environment(AppRouter.self) private var router

    var body: some View {
        if gate.access.isOn {
            Button { router.showGradual = true } label: {
                Text("وضع التدريج: مفعّل")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.22), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.bounce)
            .fixedSize()
            .accessibilityHint(Text("يعرض وش ينفتح في كل مستوى"))
        }
    }
}

/// What opens at each level, and the switch that ends the mode.
struct GradualView: View {
    var gate = Gate()
    @Environment(\.digitStyle) private var digits
    @Environment(\.dismiss) private var dismiss
    @State private var confirmStop = false

    var body: some View {
        let access = gate.access
        List {
            Section {
                Text(digits.format(String(localized: "كل ما ارتفع مستواك تنفتح لك أشياء جديدة. في المستوى \(GradualAccess.finalLevel) ينفتح كل شي ويطفى الوضع لحاله. اللي عندك من قبل ما ينقفل.")))
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
            }
            ForEach(Array(Set(AppFeature.allCases.map(\.unlockLevel))).sorted(), id: \.self) { level in
                Section(digits.format(String(localized: "المستوى \(level)"))) {
                    ForEach(AppFeature.allCases.filter { $0.unlockLevel == level }, id: \.self) { feature in
                        let open = access.isOpen(feature)
                        HStack {
                            Text(feature.arabicName).foregroundStyle(open ? Theme.textPrimary : Theme.textSecondary)
                            Spacer()
                            Image(systemName: open ? "checkmark.circle.fill" : "lock.fill")
                                .foregroundStyle(open ? Theme.primaryStrong : Theme.textSecondary)
                                .accessibilityLabel(open ? Text("مفتوح") : Text("مقفل"))
                        }
                    }
                }
            }
            if access.isOn {
                Section {
                    Button("إيقاف وضع التدريج", role: .destructive) { confirmStop = true }
                        .frame(minHeight: 44)
                } footer: {
                    Text("ينفتح لك كل شي الحين، ومستواك وخبرتك ما تتغير.")
                }
            }
        }
        .navigationTitle("وضع التدريج")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("توقف وضع التدريج؟", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("إيقاف وفتح كل شي") {
                var access = GradualStore.load()
                access.stop()
                GradualStore.save(access)
                dismiss()
            }
            Button("إلغاء", role: .cancel) {}
        }
    }
}

// MARK: - Messages

struct ToastInfo: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let symbol: String
}

/// Draws `router.toast`. Part of `appRoot()`, because a sheet covers anything the main screen draws.
struct ToastHost: ViewModifier {
    @Environment(AppRouter.self) private var router: AppRouter?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let toast = router?.toast {
                    Label(toast.text, systemImage: toast.symbol)
                        .font(.subheadline.bold())
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .shadow(color: Color.black.opacity(0.25), radius: 10, y: 4)
                        .padding(.horizontal, 20)
                        .padding(.top, 60)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .onTapGesture { router?.toast = nil }
                        .id(toast.id)
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.35), value: router?.toast)
    }
}
