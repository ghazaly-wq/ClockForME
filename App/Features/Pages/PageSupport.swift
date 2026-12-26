import HabitCore
import Observation
import SwiftUI
import UserNotifications

/// Accent colors a page can have (stored by name in `PageDefinition.accent`).
enum PageAccent: String, CaseIterable, Identifiable {
    case green, blue, purple, orange, pink, gray

    var id: String { rawValue }

    init(name: String) { self = PageAccent(rawValue: name) ?? .green }

    var color: Color {
        switch self {
        case .green: return Color(red: 0.07, green: 0.66, blue: 0.42)
        case .blue: return Color(red: 0.15, green: 0.45, blue: 0.85)
        case .purple: return Color(red: 0.52, green: 0.33, blue: 0.85)
        case .orange: return Color(red: 0.90, green: 0.52, blue: 0.10)
        case .pink: return Color(red: 0.87, green: 0.30, blue: 0.55)
        case .gray: return Color(red: 0.42, green: 0.47, blue: 0.50)
        }
    }

    var arabicName: String {
        switch self {
        case .green: return "أخضر"
        case .blue: return "أزرق"
        case .purple: return "بنفسجي"
        case .orange: return "برتقالي"
        case .pink: return "وردي"
        case .gray: return "رمادي"
        }
    }
}

/// Turns saved values into short Arabic text (hints, history list).
enum PageValueText {
    static func text(_ value: BlockValue, block: Block, digits: DigitStyle) -> String {
        switch value {
        case .text(let s): return s
        case .number(let n):
            return join(NumberFormatting.string(n, style: digits), block.unit)
        case .duration(let d):
            return NumberFormatting.convertDigits(in: NumberFormatting.clock(seconds: d), to: digits)
        case .bool(let b): return b ? "✓" : "—"
        case .rows(let rows):
            let parts = rows.compactMap { row -> String? in
                let cells = row.values.map { $0.map { NumberFormatting.string($0, style: digits) } ?? "–" }
                return cells.allSatisfy({ $0 == "–" }) ? nil : cells.joined(separator: "×")
            }
            return parts.joined(separator: " · ")
        case .flags(let flags):
            return "\(digits.format(flags.filter { $0 }.count))/\(digits.format(flags.count))"
        case .choices(let indexes):
            return indexes.compactMap { block.options.indices.contains($0) ? block.options[$0] : nil }.joined(separator: "، ")
        case .date(let date):
            return digits.format(date.formatted(date: .abbreviated, time: .shortened))
        }
    }

    static func join(_ number: String, _ unit: String) -> String {
        unit.isEmpty ? number : number + " " + unit
    }

    static func date(of day: DayKey) -> Date {
        Calendar.app.date(from: DateComponents(year: day.year, month: day.month, day: day.day)) ?? Date()
    }
}

/// Local notification for a page timer block ("انتهى المؤقت"), so it works with the app in the background.
enum PageTimerNotifier {
    private static func identifier(_ id: UUID) -> String { "com.ghazaly.habits.pagetimer.\(id.uuidString)" }

    static func schedule(id: UUID, seconds: Int, title: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = String(localized: "انتهى المؤقت")
            content.body = title
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(max(seconds, 1)), repeats: false)
            center.add(UNNotificationRequest(identifier: identifier(id), content: content, trigger: trigger))
        }
    }

    static func cancel(id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier(id)])
    }
}

/// The live state of a page being used: the session's values plus running timers and stopwatches.
@MainActor
@Observable
final class PageRuntime {
    private let values: SessionValues
    /// Finished sessions of this page (for "last time" hints, charts and the history list).
    var history: [PageSession] { didSet { refreshLastValues() } }
    /// What he entered last time, by block id. Worked out once, not on every redraw.
    private var lastValues: [String: BlockValue] = [:]
    /// Every stored session of this page (any state), for calc blocks that look back over the week.
    var allSessions: [PageSession] = []
    var timerEnds: [UUID: Date] = [:]
    private var stopwatchStarts: [UUID: Date] = [:]
    private var stopwatchBase: [UUID: Double] = [:]

    init(session: PageSession, history: [PageSession]) {
        self.values = SessionValues(session)
        self.history = history
        // From the parameter, not from `values`: this may run while a view is drawing, and reading the values there
        // would make that view depend on all of them.
        lastValues = PageLogic.lastValues(in: history, pageID: session.pageID, before: session)
    }

    /// The whole session. A view that reads this redraws on every value, so blocks read `value(_:)` instead.
    var session: PageSession {
        get { values.session }
        set {
            let isAnother = newValue.id != values.id
            values.replace(with: newValue)
            if isAnother { refreshLastValues() }
            scheduleSave()
        }
    }

    var tabID: UUID { values.tabID }
    var isFinished: Bool { values.isFinished }

    func value(_ id: UUID) -> BlockValue? { values.value(for: id) }

    func set(_ value: BlockValue?, for id: UUID) {
        values.set(value, for: id)
        scheduleSave()
    }

    func number(_ id: UUID) -> Double { value(id)?.asNumber ?? 0 }

    /// What he entered for this block last time (nil if never).
    func last(_ id: UUID) -> BlockValue? { lastValues[id.uuidString] }

    private func refreshLastValues() {
        let session = values.session
        lastValues = PageLogic.lastValues(in: history, pageID: session.pageID, before: session)
    }

    // MARK: Saving

    /// Writes the session to the database. Nil for a preview, which is never saved.
    @ObservationIgnored var save: ((PageSession) -> Void)?
    @ObservationIgnored private var needsSave = false
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    /// Saves a moment after the last change, so typing never waits for the database. The task keeps this object
    /// alive on purpose: a change made just before the page closed is still written.
    private func scheduleSave() {
        guard save != nil else { return }
        needsSave = true
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self.saveNow() }
        }
    }

    /// Writes any unsaved change right away. Call it before anything that could lose it: finishing, leaving the
    /// page or its tab, a new session, the app going to the background.
    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        guard needsSave else { return }
        needsSave = false
        save?(values.session)
    }

    // MARK: Timers

    func startTimer(_ block: Block) {
        timerEnds[block.id] = Date().addingTimeInterval(TimeInterval(block.seconds))
        PageTimerNotifier.schedule(id: block.id, seconds: block.seconds, title: block.title)
    }

    func stopTimer(_ id: UUID) {
        timerEnds[id] = nil
        PageTimerNotifier.cancel(id: id)
    }

    func remaining(_ id: UUID, now: Date) -> Double? {
        guard let end = timerEnds[id] else { return nil }
        return max(0, end.timeIntervalSince(now))
    }

    // MARK: Stopwatches

    func isRunning(_ id: UUID) -> Bool { stopwatchStarts[id] != nil }

    func elapsed(_ id: UUID, now: Date) -> Double {
        let base = stopwatchBase[id] ?? number(id)
        guard let start = stopwatchStarts[id] else { return base }
        return base + max(0, now.timeIntervalSince(start))
    }

    func toggleStopwatch(_ id: UUID, now: Date) {
        if let start = stopwatchStarts[id] {
            let total = (stopwatchBase[id] ?? 0) + max(0, now.timeIntervalSince(start))
            stopwatchStarts[id] = nil
            stopwatchBase[id] = nil
            set(.duration(total), for: id)
        } else {
            stopwatchBase[id] = number(id)
            stopwatchStarts[id] = now
        }
    }

    func resetStopwatch(_ id: UUID) {
        stopwatchStarts[id] = nil
        stopwatchBase[id] = nil
        set(nil, for: id)
    }

    /// Writes running stopwatches into the session (before saving).
    func flushStopwatches(now: Date) {
        for id in Array(stopwatchStarts.keys) {
            let total = elapsed(id, now: now)
            stopwatchBase[id] = total
            stopwatchStarts[id] = now
            set(.duration(total), for: id)
        }
    }
}

/// Makes a page's runtime the first time it is asked for. `PageUseView.init` runs again on every refresh, and making
/// the runtime there decoded the page's whole history each time only to throw it away.
@MainActor
final class PageRuntimeHolder {
    private var made: PageRuntime?

    nonisolated init() {}

    func runtime(_ make: () -> PageRuntime) -> PageRuntime {
        if let made { return made }
        let new = make()
        made = new
        return new
    }
}

/// How long the app was busy after each number typed in a page (shown in the diagnostics screen).
@MainActor
enum TypingPerformance {
    private(set) static var milliseconds: [Double] = []

    static func measure(_ work: () -> Void) {
        let start = Date()
        work()
        // The first turn of the main queue after this redraws the page; the second one runs when that is over.
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                milliseconds.append(Date().timeIntervalSince(start) * 1000)
                if milliseconds.count > 20 { milliseconds.removeFirst() }
            }
        }
    }
}

/// A text field for numbers: accepts Arabic or Western digits and keeps exactly what he is typing.
///
/// It is a real UIKit text field (not SwiftUI's `TextField`), because inside a right-to-left row SwiftUI's field
/// sometimes did not draw the digits until he left it. The value is handed to the page a moment after he pauses,
/// or when he leaves the field, so a save and a redraw of the page never run on every digit.
struct NumberInput: UIViewRepresentable {
    let placeholder: String
    let allowDecimal: Bool
    @Binding var value: Double?
    @Environment(\.digitStyle) private var digits

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Hands over the number being typed right now, without closing the keyboard.
    @MainActor static func commitActive() { Coordinator.active?.commitNow() }

    /// Hands over the number being typed and closes the keyboard.
    @MainActor static func endEditing() {
        commitActive()
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.textAlignment = .natural
        field.adjustsFontForContentSizeCategory = true
        field.font = UIFont.monospacedDigitSystemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular
        )
        field.textColor = UIColor(Theme.textPrimary)
        field.tintColor = UIColor(Theme.primaryStrong)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)

        let bar = UIToolbar()
        bar.sizeToFit()
        bar.items = [
            UIBarButtonItem(systemItem: .flexibleSpace),
            UIBarButtonItem(title: "تم", style: .done, target: context.coordinator, action: #selector(Coordinator.done))
        ]
        field.inputAccessoryView = bar
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        field.keyboardType = allowDecimal ? .decimalPad : .numberPad
        field.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: UIColor(Theme.textSecondary).withAlphaComponent(0.6)]
        )
        // Never rewrite what he is typing; only follow outside changes (clear fields, loading a session…).
        if !field.isFirstResponder {
            let shown = value.map { NumberFormatting.string($0, style: digits) } ?? ""
            if field.text != shown { field.text = shown }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 60, height: max(22, uiView.intrinsicContentSize.height))
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: NumberInput
        private var pending: Task<Void, Never>?
        /// The field being typed in, if any.
        fileprivate static weak var active: Coordinator?
        private weak var field: UITextField?

        init(_ parent: NumberInput) { self.parent = parent }

        @objc func changed(_ field: UITextField) {
            pending?.cancel()
            pending = Task { [weak self, weak field] in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let self, let field else { return }
                self.commit(field)
            }
        }

        @objc func done() {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            self.field = field
            Self.active = self
        }

        func commitNow() {
            pending?.cancel()
            if let field { commit(field) }
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            pending?.cancel()
            commit(field)
            if Self.active === self { Self.active = nil }
            // Show the value the way the page keeps it (digit style, no trailing dot).
            field.text = parent.value.map { NumberFormatting.string($0, style: parent.digits) } ?? ""
        }

        private func commit(_ field: UITextField) {
            let parsed = NumberFormatting.parse(field.text ?? "")
            guard parsed != parent.value else { return }
            TypingPerformance.measure { parent.value = parsed }
        }
    }
}
