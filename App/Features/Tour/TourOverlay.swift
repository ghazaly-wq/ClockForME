import HabitCore
import SwiftUI

enum TourText {
    static func message(for step: TourStep) -> String {
        switch step {
        case .hello: return String(localized: "هلا! أنا هنا أعرّفك على وقّت لي. دقيقتين ونخلص.")
        case .openTasks: return String(localized: "هذي صفحة المهمات، قلب التطبيق. اضغط عليها.")
        case .addTask: return String(localized: "اضغط + ونسوي أول مهمة.")
        case .nameTask: return String(localized: "وش العادة اللي تبي تبدأ فيها؟ اختر وحدة أو اكتبها بنفسك.")
        case .repeatTask: return String(localized: "خلها تتكرر: اختر «أسبوعي»، وتجيك كل يوم.")
        case .saveTask: return String(localized: "ممتاز! اضغط «حفظ».")
        case .completeTask: return String(localized: "إذا خلصتها، اضغط الدائرة. جربها الحين.")
        case .seeProgress: return String(localized: "شفت؟ يومك تقدم وأخذت خبرة. إذا أنجزت 60% من مهماتك الرئيسية يزيد الستريك.")
        case .addAlarmTask: return String(localized: "الحين نسوي مهمة ترن لك. اضغط +.")
        case .nameAlarmTask: return String(localized: "وش تبيني أذكرك فيه؟")
        case .turnAlarmOn: return String(localized: "فعّل التنبيه من هنا.")
        case .chooseTime: return String(localized: "تقدر تربطه بالصلاة، ويتغير وقته معها كل يوم. اختر «الصلاة»، أو خله على الساعة.")
        case .saveAlarmTask: return String(localized: "اختر الوقت اللي يناسبك واحفظ. إذا طلب الآيفون إذن المنبهات وافق، عشان يرن.")
        case .openAlarms: return String(localized: "وهنا تلقى كل تنبيهاتك. اضغط عليها.")
        case .openAchievements: return String(localized: "وهنا مستواك وإنجازاتك وجوائزك.")
        case .openPages: return String(localized: "وهنا تبني صفحاتك الخاصة: تمارين، قراءة، موية...")
        case .settings: return String(localized: "والإعدادات من هنا، وتقدر تعيد الجولة منها أي وقت. بالتوفيق!")
        }
    }

    /// The label of the tour's own button, for the steps that have one.
    static func button(for step: TourStep) -> String? {
        switch step {
        case .hello: return String(localized: "يلا")
        case .nameTask, .nameAlarmTask, .seeProgress: return String(localized: "التالي")
        case .chooseTime: return String(localized: "خلها ساعة")
        case .settings: return String(localized: "خلصنا")
        default: return nil
        }
    }

    static func suggestions(for step: TourStep) -> [String] {
        switch step {
        case .nameTask: return ["أقرأ 10 صفحات", "أمشي نص ساعة", "أراجع دروسي", "أشرب موية"]
        case .nameAlarmTask: return ["أذكار الصباح", "الجيم", "المذاكرة", "أنام بدري"]
        default: return []
        }
    }

    static func mood(for step: TourStep) -> MascotMood {
        switch step {
        case .hello: return .waving
        case .seeProgress, .settings: return .celebrating
        case .nameTask, .nameAlarmTask: return .happy
        default: return .pointing
        }
    }
}

/// Everything dark except the target, and the character next to it saying what to do.
struct TourOverlay: View {
    let isEditor: Bool
    @Environment(TourController.self) private var tour
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.digitStyle) private var digits
    @State private var area: CGRect = .zero

    var body: some View {
        ZStack {
            if let step = tour.step, step.isInEditor == isEditor {
                content(step)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.45), value: tour.step)
    }

    /// The target in this view's coordinates, or nil when it isn't on screen.
    private func hole(for step: TourStep) -> CGRect? {
        guard let target = step.target, let frame = tour.frames[target], frame.width > 1, frame.height > 1 else { return nil }
        let local = frame.offsetBy(dx: -area.minX, dy: -area.minY)
        guard CGRect(origin: .zero, size: area.size).insetBy(dx: -1, dy: -1).contains(CGPoint(x: local.midX, y: local.midY)) else { return nil }
        return local.insetBy(dx: -6, dy: -6)
    }

    private func content(_ step: TourStep) -> some View {
        let hole = hole(for: step)
        let onTop = hole.map { $0.midY > area.height * 0.5 } ?? false
        // The character comes from the side farther from the target.
        let fromRight = hole.map { $0.midX < area.width * 0.5 } ?? true
        return ZStack {
            HoleShape(hole: hole ?? .zero)
                .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
                .contentShape(HoleShape(hole: hole ?? .zero), eoFill: true)
                .onTapGesture {}
                // Without a visible target nothing is blocked, so the owner can scroll to it.
                .allowsHitTesting(hole != nil || step.target == nil)
                .overlay { if let hole { TourRing(rect: hole) } }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { area = $0 }
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    skipButton
                }
                if !onTop { Spacer(minLength: 0) }
                speech(step, fromRight: fromRight)
                    .padding(.top, onTop ? 12 : 0)
                    .padding(.bottom, onTop ? 0 : 24)
                    .id(step)
                    .transition(reduceMotion ? .opacity : .move(edge: fromRight ? .trailing : .leading).combined(with: .opacity))
                if onTop { Spacer(minLength: 0) }
            }
        }
        // Plain screen coordinates for the geometry; the text sets its own direction.
        .environment(\.layoutDirection, .leftToRight)
    }

    private var skipButton: some View {
        Button { tour.skip() } label: {
            Text("تخطي")
                .font(.subheadline.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(Color.black.opacity(0.55), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.bounce)
        .padding(.trailing, 14)
        .padding(.top, 4)
        .accessibilityLabel(Text("تخطي الجولة"))
        .accessibilityIdentifier("tour.skip")
    }

    private func speech(_ step: TourStep, fromRight: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 4) {
            if fromRight { bubble(step) }
            MascotView(mood: TourText.mood(for: step))
                .frame(width: 116, height: 132)
                // Pictures of it look and point to the left; it turns around when it stands on the left.
                .scaleEffect(x: fromRight ? 1 : -1)
                .offset(x: fromRight ? 14 : -14)
            if !fromRight { bubble(step) }
        }
        .padding(fromRight ? .leading : .trailing, 16)
    }

    private func bubble(_ step: TourStep) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(digits.format(TourText.message(for: step)))
                .font(.body.bold())
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            let names = TourText.suggestions(for: step)
            if !names.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                    ForEach(names, id: \.self) { name in
                        ChoiceChip(label: digits.format(name), isSelected: false) { tour.pickedName = digits.format(name) }
                    }
                }
            }
            if let label = TourText.button(for: step) {
                let waitsForName = !names.isEmpty && !tour.hasName
                Button { tour.report(.next) } label: {
                    Text(label).font(.headline).frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.bouncePillProminent)
                .disabled(waitsForName)
                .opacity(waitsForName ? 0.4 : 1)
                .accessibilityIdentifier("tour.next")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Color.black.opacity(0.3), radius: 12, y: 4)
        .environment(\.layoutDirection, .rightToLeft)
        .accessibilityElement(children: .contain)
    }
}

/// The whole area minus a rounded hole.
private struct HoleShape: Shape {
    var hole: CGRect

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(hole.minX, hole.minY), AnimatablePair(hole.width, hole.height)) }
        set { hole = CGRect(x: newValue.first.first, y: newValue.first.second, width: newValue.second.first, height: newValue.second.second) }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        if hole.width > 0, hole.height > 0 { path.addRoundedRect(in: hole, cornerSize: CGSize(width: 14, height: 14)) }
        return path
    }
}

/// The pulsing ring around the target.
private struct TourRing: View {
    let rect: CGRect
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .stroke(Theme.primary, lineWidth: 4)
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.white.opacity(pulse ? 0 : 0.8), lineWidth: 3)
                    .scaleEffect(pulse ? 1.12 : 1)
            }
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.1).repeatForever(autoreverses: false)) { pulse = true }
            }
    }
}
